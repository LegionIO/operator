require 'logger'

module LegionOperator
  # Reconciler handles the desired-state logic for a single LegionWorker CR.
  # It is called by the Controller whenever a watch event is received and is
  # responsible for bringing the cluster state in line with the spec.
  class Reconciler
    FINALIZER = 'legionio.dev/cleanup'

    def initialize(k8s_client:, logger: ::Logger.new($stdout))
      @k8s    = k8s_client
      @logger = logger
    end

    # Reconcile a LegionWorker resource.
    #
    # @param resource [Kubeclient::Resource] the LegionWorker CR
    def reconcile(resource)
      name      = resource.metadata.name
      namespace = resource.metadata.namespace
      spec      = resource.spec

      @logger.info("reconciling LegionWorker #{namespace}/#{name}")

      if being_deleted?(resource)
        handle_deletion(resource)
        return
      end

      ensure_finalizer(resource)
      ensure_deployment(resource, spec)
      update_status(resource, spec)
    rescue StandardError => e
      @logger.error("reconcile failed for #{resource&.metadata&.name}: #{e.message}")
      @logger.debug(e.backtrace.join("\n"))
      mark_failed(resource, e.message)
    end

    private

    def being_deleted?(resource)
      !resource.metadata.deletionTimestamp.nil?
    end

    def handle_deletion(resource)
      name      = resource.metadata.name
      namespace = resource.metadata.namespace
      @logger.info("handling deletion of LegionWorker #{namespace}/#{name}")

      # Remove managed Deployment if it exists.
      deployment = @k8s.get_deployment(deployment_name(name), namespace)
      if deployment
        @k8s.apps_client.delete_deployment(deployment_name(name), namespace)
        @logger.info("deleted Deployment #{deployment_name(name)}")
      end

      remove_finalizer(resource)
    end

    def ensure_finalizer(resource)
      finalizers = resource.metadata.finalizers || []
      return if finalizers.include?(FINALIZER)

      resource.metadata.finalizers = finalizers + [FINALIZER]
      @k8s.update_legion_worker_status(resource)
    end

    def remove_finalizer(resource)
      finalizers = (resource.metadata.finalizers || []).reject { |f| f == FINALIZER }
      resource.metadata.finalizers = finalizers
      @k8s.update_legion_worker_status(resource)
    end

    def ensure_deployment(resource, spec)
      name      = resource.metadata.name
      namespace = resource.metadata.namespace
      dep_name  = deployment_name(name)

      existing = @k8s.get_deployment(dep_name, namespace)
      desired  = build_deployment(name, namespace, spec)

      if existing
        @logger.info("updating Deployment #{namespace}/#{dep_name}")
        desired.metadata.resourceVersion = existing.metadata.resourceVersion
        @k8s.update_deployment(desired)
      else
        @logger.info("creating Deployment #{namespace}/#{dep_name}")
        @k8s.create_deployment(desired)
      end
    end

    def build_deployment(name, namespace, spec)
      replicas     = spec.replicas || 1
      image        = spec.image || 'legionio/legion:latest'
      role_profile = spec.roleProfile || 'core'
      extensions   = spec.extensions || []
      rmq_host     = spec.dig(:rabbitmq, :host) || 'rabbitmq.legionio.svc'
      rmq_port     = spec.dig(:rabbitmq, :port) || 5672

      cpu_req  = spec.dig(:resources, :requests, :cpu)    || '250m'
      mem_req  = spec.dig(:resources, :requests, :memory) || '512Mi'
      cpu_lim  = spec.dig(:resources, :limits, :cpu)      || '1000m'
      mem_lim  = spec.dig(:resources, :limits, :memory)   || '2Gi'

      Kubeclient::Resource.new(
        apiVersion: 'apps/v1',
        kind: 'Deployment',
        metadata: {
          name:      deployment_name(name),
          namespace: namespace,
          labels: {
            'app.kubernetes.io/name'       => deployment_name(name),
            'app.kubernetes.io/managed-by' => 'legion-operator',
            'legionio.dev/worker'          => name
          },
          ownerReferences: owner_reference(name, namespace)
        },
        spec: {
          replicas: replicas,
          selector: {
            matchLabels: { 'app.kubernetes.io/name' => deployment_name(name) }
          },
          template: {
            metadata: {
              labels: {
                'app.kubernetes.io/name'  => deployment_name(name),
                'legionio.dev/worker'     => name,
                'legionio.dev/profile'    => role_profile
              }
            },
            spec: {
              containers: [
                {
                  name:  'legion',
                  image: image,
                  env: build_env(role_profile, extensions, rmq_host, rmq_port),
                  resources: {
                    requests: { cpu: cpu_req, memory: mem_req },
                    limits:   { cpu: cpu_lim, memory: mem_lim }
                  },
                  livenessProbe: {
                    httpGet: { path: '/healthz', port: 4567 },
                    initialDelaySeconds: 30,
                    periodSeconds: 10
                  },
                  readinessProbe: {
                    httpGet: { path: '/readyz', port: 4567 },
                    initialDelaySeconds: 10,
                    periodSeconds: 5
                  }
                }
              ]
            }
          }
        }
      )
    end

    def build_env(role_profile, extensions, rmq_host, rmq_port)
      env = [
        { name: 'LEGION_ROLE_PROFILE', value: role_profile },
        { name: 'LEGION_RABBITMQ_HOST', value: rmq_host },
        { name: 'LEGION_RABBITMQ_PORT', value: rmq_port.to_s }
      ]
      env << { name: 'LEGION_EXTENSIONS', value: extensions.join(',') } unless extensions.empty?
      env
    end

    def owner_reference(worker_name, namespace)
      worker = @k8s.get_legion_worker(worker_name, namespace)
      return [] unless worker

      [
        {
          apiVersion:         'legionio.dev/v1alpha1',
          kind:               'LegionWorker',
          name:               worker.metadata.name,
          uid:                worker.metadata.uid,
          controller:         true,
          blockOwnerDeletion: true
        }
      ]
    rescue StandardError
      []
    end

    def update_status(resource, spec)
      name      = resource.metadata.name
      namespace = resource.metadata.namespace
      dep       = @k8s.get_deployment(deployment_name(name), namespace)

      ready_replicas = dep&.status&.readyReplicas || 0
      desired        = spec.replicas || 1
      phase          = determine_phase(ready_replicas, desired)

      resource.status ||= Kubeclient::Resource.new
      resource.status.phase        = phase
      resource.status.replicas     = desired
      resource.status.readyReplicas = ready_replicas
      resource.status.conditions   = build_conditions(phase)

      @k8s.update_legion_worker_status(resource)
      @logger.info("status updated for #{namespace}/#{name}: phase=#{phase} ready=#{ready_replicas}/#{desired}")
    end

    def mark_failed(resource, message)
      return unless resource

      resource.status ||= Kubeclient::Resource.new
      resource.status.phase = 'Failed'
      resource.status.conditions = [
        {
          type:               'Ready',
          status:             'False',
          lastTransitionTime: ::Time.now.utc.iso8601,
          reason:             'ReconcileError',
          message:            message
        }
      ]
      @k8s.update_legion_worker_status(resource)
    rescue StandardError => e
      @logger.error("failed to write Failed status: #{e.message}")
    end

    def determine_phase(ready, desired)
      return 'Pending'  if ready.zero?
      return 'Running'  if ready >= desired
      'Pending'
    end

    def build_conditions(phase)
      [
        {
          type:               'Ready',
          status:             phase == 'Running' ? 'True' : 'False',
          lastTransitionTime: ::Time.now.utc.iso8601,
          reason:             phase == 'Running' ? 'DeploymentReady' : 'DeploymentNotReady',
          message:            phase == 'Running' ? 'All replicas are ready' : 'Waiting for replicas to become ready'
        }
      ]
    end

    def deployment_name(worker_name)
      "legion-worker-#{worker_name}"
    end
  end
end
