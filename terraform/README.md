# EKS Cluster with Multi-Arch Karpenter

This Terraform project provisions an AWS EKS cluster with a dedicated VPC and Karpenter. It is configured to provide **x86 (Intel/AMD) nodes by default**, with an **opt-in model for ARM64 (Graviton) nodes**.

## Prerequisites

* Terraform >= 1.3.0
* AWS CLI configured
* `kubectl` installed

## Deployment

1. Initialize and apply:
   ```bash
   terraform init
   ```
   ```bash
   terraform apply
   ```
2. Configure kubeconfig:
   ```bash
   aws eks update-kubeconfig --name <cluster-name> --region <region>
   ```

---

## How to: Targeting Architectures

The cluster uses two NodePools. One is open (default), and the Graviton pool is "tainted" to prevent accidental scheduling of incompatible workloads.

You can find complete YAML examples in the `examples/` directory.

### 1. Run on Intel/AMD (Standard x86 - Default)
Since the x86 NodePool has no taints, any standard deployment will automatically provision and run on x86 nodes. No special configuration is required.

**Option A: Apply the example file**
```bash
kubectl apply -f examples/deployment-x86.yaml
```

**YAML manifest**
```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: x86-app
spec:
  replicas: 1
  selector:
    matchLabels:
      app: x86-app
  template:
    metadata:
      labels:
        app: x86-app
    spec:
      containers:
      - name: nginx
        image: nginx:latest
```

### 2. Run on Graviton
To use Graviton instances, your deployment **must** include both the architectural selector and the specific toleration for the Graviton taint.

**Option A: Apply the example file**
```bash
kubectl apply -f examples/deployment-graviton.yaml
```

**Option B: Full YAML manifest**
```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: graviton-app
spec:
  replicas: 1
  selector:
    matchLabels:
      app: graviton-app
  template:
    metadata:
      labels:
        app: graviton-app
    spec:
      # Required: Target arm64 architecture
      nodeSelector:
        kubernetes.io/arch: arm64
      # Required: Bypass the 'hardware=graviton' taint
      tolerations:
      - key: "hardware"
        operator: "Equal"
        value: "graviton"
        effect: "NoSchedule"
      containers:
      - name: nginx
        image: nginx:latest
```

## Troubleshooting
If a pod targeting Graviton stays in `Pending` state, verify:
1. The image supports `arm64`.
2. Both `nodeSelector` and `tolerations` are correctly defined in the pod spec.