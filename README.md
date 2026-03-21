# LegionIO Kubernetes Operator

A minimal Ruby-based Kubernetes operator that manages `LegionWorker` custom resources. It watches for `LegionWorker` CRs and reconciles them into Kubernetes Deployments with the correct role profile, extensions, and RabbitMQ configuration.

## Version

`0.1.0` — scaffold. The reconciliation loop, CRD, RBAC, and Deployment management are in place. Extension points are clearly marked for follow-on work.

## Architecture

```
bin/legion-operator
  └── LegionOperator::Controller      # watch loop (kubeclient)
        └── LegionOperator::Reconciler  # desired-state logic
              └── LegionOperator::KubernetesClient  # API wrapper
```

The operator uses [kubeclient](https://github.com/ManageIQ/kubeclient) to communicate with the Kubernetes API. It runs a persistent watch against the `LegionWorker` CRD and calls the reconciler on every `ADDED`/`MODIFIED` event.

## Custom Resource: LegionWorker

```yaml
apiVersion: legionio.dev/v1alpha1
kind: LegionWorker
metadata:
  name: my-workers
  namespace: legionio
spec:
  replicas: 2
  image: legionio/legion:latest
  roleProfile: core          # core | cognitive | service | dev | custom
  extensions:
    - lex-node
    - lex-tasker
  resources:
    requests:
      cpu: "250m"
      memory: "512Mi"
    limits:
      cpu: "1000m"
      memory: "2Gi"
  rabbitmq:
    host: rabbitmq.legionio.svc
    port: 5672
```

### Status fields

| Field | Description |
|---|---|
| `phase` | `Pending`, `Running`, `Failed`, or `Terminating` |
| `replicas` | Desired replica count from spec |
| `readyReplicas` | Ready replicas reported by the managed Deployment |
| `conditions` | Standard Kubernetes condition array |

## Quick start

### Prerequisites

- Kubernetes 1.28+
- `kubectl` configured against your cluster
- Docker (to build the operator image)

### Install CRD and RBAC

```bash
kubectl create namespace legionio
kubectl apply -f config/crd/legionworker-crd.yaml
kubectl apply -f config/rbac/service-account.yaml
kubectl apply -f config/rbac/role.yaml
kubectl apply -f config/rbac/role-binding.yaml
```

### Build and push the operator image

```bash
docker build -t legionio/legion-operator:latest .
docker push legionio/legion-operator:latest
```

### Deploy the operator

```bash
kubectl apply -f config/manager/deployment.yaml
```

### Apply a sample LegionWorker

```bash
kubectl apply -f config/samples/legionworker-sample.yaml
kubectl get legionworkers -n legionio
```

### Run locally (against a remote cluster)

```bash
bundle install
OPERATOR_NAMESPACE=legionio bundle exec ruby bin/legion-operator
```

## Configuration

| Environment variable | Default | Description |
|---|---|---|
| `OPERATOR_NAMESPACE` | (all namespaces) | Restrict the watch to a single namespace |
| `LOG_LEVEL` | `info` | `debug`, `info`, `warn`, or `error` |

## Development

```bash
bundle install
bundle exec rspec      # no specs yet — scaffold only
bundle exec rubocop
```

## Repository layout

```
operator/
├── README.md
├── Gemfile
├── Dockerfile
├── config/
│   ├── crd/legionworker-crd.yaml
│   ├── rbac/{role,role-binding,service-account}.yaml
│   ├── manager/deployment.yaml
│   └── samples/legionworker-sample.yaml
├── lib/
│   ├── legion_operator.rb
│   └── legion_operator/
│       ├── version.rb
│       ├── controller.rb
│       ├── reconciler.rb
│       └── kubernetes_client.rb
└── bin/
    └── legion-operator
```

## License

Apache-2.0
