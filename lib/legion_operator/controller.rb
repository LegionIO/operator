require 'logger'

module LegionOperator
  # Controller watches LegionWorker CRs and drives the reconciliation loop.
  #
  # Watch events arrive from the Kubernetes API server over a persistent HTTP
  # connection. Each event is handed off to a Reconciler instance. The loop
  # automatically re-establishes the watch after disconnections, bookmarking
  # the last seen resourceVersion so no events are skipped.
  class Controller
    WATCH_TIMEOUT_SECONDS = 60
    RETRY_BACKOFF_SECONDS = 5

    def initialize(k8s_client:, reconciler: nil, namespace: nil, logger: ::Logger.new($stdout))
      @k8s        = k8s_client
      @reconciler = reconciler || Reconciler.new(k8s_client: k8s_client, logger: logger)
      @namespace  = namespace
      @logger     = logger
      @running    = false
    end

    # Start the watch loop. Blocks until #stop is called or the process exits.
    def run
      @running = true
      @logger.info("legion-operator controller starting (namespace=#{@namespace || 'all'})")

      trap('INT')  { stop }
      trap('TERM') { stop }

      resource_version = latest_resource_version
      @logger.info("starting watch from resourceVersion=#{resource_version}")

      while @running
        resource_version = watch_loop(resource_version)
      end

      @logger.info('legion-operator controller stopped')
    end

    # Signal the watch loop to exit cleanly.
    def stop
      @logger.info('shutdown signal received, stopping controller')
      @running = false
    end

    private

    def latest_resource_version
      list = @k8s.list_legion_workers(namespace: @namespace)
      list.metadata.resourceVersion
    rescue StandardError => e
      @logger.warn("could not fetch initial resourceVersion: #{e.message}")
      '0'
    end

    def watch_loop(resource_version)
      @k8s.watch_legion_workers(namespace: @namespace, resource_version: resource_version) do |event|
        break unless @running

        resource_version = event.object.metadata.resourceVersion
        handle_event(event)
      end

      resource_version
    rescue Kubeclient::HttpError => e
      if e.error_code == 410
        # Gone — resourceVersion too old, re-list from scratch.
        @logger.warn('resourceVersion expired (410), re-listing')
        latest_resource_version
      else
        @logger.error("watch HTTP error #{e.error_code}: #{e.message}")
        sleep(RETRY_BACKOFF_SECONDS)
        resource_version
      end
    rescue StandardError => e
      @logger.error("watch error: #{e.message}, retrying in #{RETRY_BACKOFF_SECONDS}s")
      sleep(RETRY_BACKOFF_SECONDS)
      resource_version
    end

    def handle_event(event)
      type     = event.type
      resource = event.object

      name      = resource.metadata.name
      namespace = resource.metadata.namespace

      @logger.debug("event #{type} for LegionWorker #{namespace}/#{name}")

      case type
      when 'ADDED', 'MODIFIED'
        @reconciler.reconcile(resource)
      when 'DELETED'
        @logger.info("LegionWorker #{namespace}/#{name} deleted, no action required")
      when 'ERROR'
        @logger.error("watch stream error event: #{resource.inspect}")
      else
        @logger.warn("unknown event type: #{type}")
      end
    rescue StandardError => e
      @logger.error("handle_event raised: #{e.message}")
      @logger.debug(e.backtrace.join("\n"))
    end
  end
end
