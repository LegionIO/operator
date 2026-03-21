require 'kubeclient'

module LegionOperator
  class KubernetesClient
    LEGION_API_GROUP    = 'legionio.dev'
    LEGION_API_VERSION  = 'v1alpha1'

    attr_reader :core_client, :apps_client, :legion_client

    def initialize
      config = load_config
      @core_client   = build_client(config, 'v1', nil)
      @apps_client   = build_client(config, 'v1', 'apps')
      @legion_client = build_client(config, LEGION_API_VERSION, LEGION_API_GROUP)
    end

    # Fetch a LegionWorker CR by name and namespace.
    def get_legion_worker(name, namespace)
      legion_client.get_legion_worker(name, namespace)
    end

    # List all LegionWorker CRs, optionally filtered by namespace.
    def list_legion_workers(namespace: nil)
      if namespace
        legion_client.get_legion_workers(namespace: namespace)
      else
        legion_client.get_legion_workers
      end
    end

    # Watch LegionWorker CRs and yield each event hash.
    def watch_legion_workers(namespace: nil, resource_version: nil, &block)
      options = {}
      options[:namespace]       = namespace if namespace
      options[:resource_version] = resource_version if resource_version
      legion_client.watch_legion_workers(**options, &block)
    end

    # Update the status subresource of a LegionWorker CR.
    def update_legion_worker_status(resource)
      legion_client.update_legion_worker(resource)
    end

    # Fetch a Deployment by name and namespace.
    def get_deployment(name, namespace)
      apps_client.get_deployment(name, namespace)
    rescue Kubeclient::ResourceNotFoundError
      nil
    end

    # Create a Deployment.
    def create_deployment(deployment)
      apps_client.create_deployment(deployment)
    end

    # Update an existing Deployment.
    def update_deployment(deployment)
      apps_client.update_deployment(deployment)
    end

    private

    def load_config
      if File.exist?(Kubeclient::Config::KUBE_CONFIG_DEFAULT_LOCATION)
        Kubeclient::Config.read(Kubeclient::Config::KUBE_CONFIG_DEFAULT_LOCATION)
      else
        # Fall back to in-cluster config (ServiceAccount token mount).
        Kubeclient::Config.read('/var/run/secrets/kubernetes.io/serviceaccount/token')
      end
    rescue StandardError
      # Return a minimal in-cluster configuration struct.
      InClusterConfig.new
    end

    def build_client(config, version, api_group)
      if config.is_a?(InClusterConfig)
        endpoint = api_group ? "https://kubernetes.default.svc/apis/#{api_group}" : 'https://kubernetes.default.svc/api'
        Kubeclient::Client.new(
          endpoint,
          version,
          ssl_options: { ca_file: '/var/run/secrets/kubernetes.io/serviceaccount/ca.crt' },
          auth_options: { bearer_token_file: '/var/run/secrets/kubernetes.io/serviceaccount/token' }
        )
      else
        context = config.context
        endpoint = api_group ? "#{context.api_endpoint}/apis/#{api_group}" : "#{context.api_endpoint}/api"
        Kubeclient::Client.new(
          endpoint,
          version,
          ssl_options: context.ssl_options,
          auth_options: context.auth_options
        )
      end
    end

    # Minimal struct representing in-cluster config detection.
    InClusterConfig = ::Data.define
  end
end
