# operator: LegionIO Kubernetes Operator

**Repository Level 3 Documentation**
- **Parent**: `/Users/miverso2/rubymine/legion/CLAUDE.md`

## Purpose

A minimal Ruby-based Kubernetes operator that manages `LegionWorker` custom resources (CRDs). Watches for `LegionWorker` CRs and reconciles them into Kubernetes Deployments with the correct role profile, extension list, and RabbitMQ configuration.

**GitHub**: https://github.com/LegionIO/operator
**Version**: 0.1.0 (scaffold)
**License**: Apache-2.0

## Architecture

```
bin/legion-operator
  └── LegionOperator::Controller      # watch loop (kubeclient)
        └── LegionOperator::Reconciler  # desired-state logic
              └── LegionOperator::KubernetesClient  # API wrapper
```

## Key Files

| Path | Purpose |
|------|---------|
| `bin/legion-operator` | Entry point: starts the controller watch loop |
| `lib/legion_operator.rb` | Module entry |
| `lib/legion_operator/version.rb` | VERSION constant |
| `lib/legion_operator/controller.rb` | Persistent watch loop via kubeclient |
| `lib/legion_operator/reconciler.rb` | Desired-state reconciliation (ADDED/MODIFIED events) |
| `lib/legion_operator/kubernetes_client.rb` | Kubernetes API wrapper |
| `config/crd/legionworker-crd.yaml` | LegionWorker CRD definition |
| `config/rbac/` | ClusterRole, ClusterRoleBinding, ServiceAccount |
| `config/manager/deployment.yaml` | Operator Deployment manifest |
| `config/samples/legionworker-sample.yaml` | Example LegionWorker CR |
| `Dockerfile` | Container image build |

## Custom Resource: LegionWorker

```yaml
apiVersion: legionio.dev/v1alpha1
kind: LegionWorker
spec:
  replicas: 2
  image: legionio/legion:latest
  roleProfile: core   # core | cognitive | service | dev | custom
  extensions:
    - lex-node
    - lex-tasker
  resources: { requests: { cpu: "250m", memory: "512Mi" }, limits: { cpu: "1000m", memory: "2Gi" } }
  rabbitmq: { host: rabbitmq.legionio.svc, port: 5672 }
```

## Status

Scaffold only. Reconciliation loop, CRD, RBAC, and Deployment management are in place. Extension points are marked for follow-on implementation.

## Dependencies

| Gem | Purpose |
|-----|---------|
| `kubeclient` (~> 4.12) | Kubernetes API client |
| `logger` (~> 1.6) | Logging |

## Development

```bash
bundle install
bundle exec rubocop
OPERATOR_NAMESPACE=legionio bundle exec ruby bin/legion-operator
```

---

**Maintained By**: Matthew Iverson (@Esity)
