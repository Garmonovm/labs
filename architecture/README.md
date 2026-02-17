# Innovate Inc. — Cloud Architecture (AWS)

## Overview

Innovate Inc. is building a web application with a React SPA frontend, Python/Flask microservices backend, and PostgreSQL database. The initial traffic is low (hundreds of users/day) but expected to grow to millions. Sensitive user data is handled. The team wants CI/CD and managed Kubernetes.

This document describes the high-level AWS architecture covering accounts, networking, EKS, database, CI/CD, monitoring, and security.

---

## HLD

![HLD](./Architecture.png)

---

## 1. Cloud Environment Structure

We use a multi-account setup with AWS Organizations. The Organization and IAM Identity Center are configured manually (one-time), while all infrastructure (VPC, EKS, Aurora, etc.) is managed with Terraform.

| Account | Purpose |
|---------|---------|
| **Management** | AWS Organizations, SSO (IAM Identity Center), billing, SCPs |
| **Shared Services** | ECR container registry, centralized logging bucket |
| **Development** | Dev EKS cluster, dev Aurora ,  possibly sandbox innovation |
| **Staging** | Staging EKS cluster, staging Aurora |
| **Production** | Prod EKS cluster, prod Aurora, CloudFront, Route 53 |


- Security isolation — a compromised dev or staging accounts can't touch prod.
- Billing per environment via Organization in the management account.
- Independent service quotas — dev can't exhaust prod limits.

**Access management:**

- IAM Identity Center (SSO) with Permission Sets configured manually. MFA required.
- SCPs managed via Terraform to enforce guardrails (deny actions outside approved region, prevent disabling CloudTrail.)

---

## 2. Network Design

### IP Addressing Strategy Per Environment

| Environment | VPC CIDR | Public Subnets | Private Subnets | Database Subnets |
|---|---|---|---|---|
| **Development** | `10.1.0.0/16` | `10.1.0.0/24`, `10.1.1.0/24`, `10.1.2.0/24` | `10.1.10.0/22`, `10.1.14.0/22`, `10.1.18.0/22` | `10.1.100.0/24`, `10.1.101.0/24`, `10.1.102.0/24` |
| **Staging** | `10.2.0.0/16` | `10.2.0.0/24`, `10.2.1.0/24`, `10.2.2.0/24` | `10.2.10.0/22`, `10.2.14.0/22`, `10.2.18.0/22` | `10.2.100.0/24`, `10.2.101.0/24`, `10.2.102.0/24` |
| **Production** | `10.3.0.0/16` | `10.3.0.0/24`, `10.3.1.0/24`, `10.3.2.0/24` | `10.3.10.0/22`, `10.3.14.0/22`, `10.3.18.0/22` | `10.3.100.0/24`, `10.3.101.0/24`, `10.3.102.0/24` |

Each environment gets its own VPC. Production VPC layout:

 - **Public** (3 AZs) NAT Gateways, VPN endpoint.
 - **Private** (3 AZs) EKS nodes, Internal ALB, application pods
 - **Database** (3 AZs)  Aurora PostgreSQL only



### Network Security

- **CloudFront is the only public entry point.** The ALB is internal — it only accepts traffic from CloudFront via VPC Origin.
- **AWS WAF** attached to CloudFront with AWS managed rules (OWASP).
- **Security Groups** control traffic between layers: CloudFront → ALB, ALB → EKS nodes, EKS nodes → Aurora.
- **No public IPs** on EKS nodes. All outbound traffic goes through NAT Gateways.
- **VPC Endpoints** (PrivateLink) for ECR, S3, STS, Secrets Manager, CloudWatch — keeps traffic off the internet and reduces NAT costs.
- **AWS Client VPN** for engineer access to private resources (EKS API, ArgoCD UI, Grafana).
- **EKS API endpoint** is public + private, with the public endpoint restricted to VPN CIDR only.

---

## 3. Compute Platform (Amazon EKS)

### Cluster setup

- **EKS 1.35** with AWS-managed control plane and managed node-groups.
- **API endpoint:** public + private. Public access whitelisted to VPN CIDR only.
- **GitLab runners** run inside the EKS cluster as pods — they access the API server via the private endpoint, so no external IP whitelisting is needed for CI/CD.
- **Ingress:** AWS Load Balancer Controller creating an internal ALB with ACM certificate.
- **DNS:** ExternalDNS automatically creates Route 53 records from Kubernetes Ingress annotations.

### Node groups and scaling

We use a **system managed node group** for platform components and **Karpenter** for application workloads:

 - **Development** uses *Spot* instances only. Cost-effective

 - **Staging** uses *Spot* instances with On-Demand as a fallback. For predictable test.

 - **Production**  only *On-Demand* instances. Guaranteed.

Karpenter picks the right instance size based on pending pod requirements, consolidates underutilized nodes, and distributes across 3 AZs.
HPA scales pods based on CPU (target 70%), min 2 replicas per microservice for HA.

---

### Containerization

- **Image building:** GitLab CI builds Docker images, checks and perform tests for image.
- **Scanning:** Linter, Trivy scan vulnarabilities in CI pipeline, fail on Critical/High. ECR scanning on push.
- **Registry:** Amazon ECR with lifecycle policies (keep last 30 tags, expire untagged after 7 days), immutable tags in prod.
- **Deployment:** ArgoCD (GitOps) watches the manifests repo and syncs to the cluster. Promotions via merge requests in GitLab.

---

## 4. Database — Aurora PostgreSQL Serverless v2

### Why Aurora Serverless v2 (instead of standard RDS)

With standard RDS PostgreSQL it requires to handle:
- Manual instance resize when traffic grows or drops (causes downtime).
- Manual storage increase.
- Manual read replica creation and removal.

Aurora Serverless v2 handles all of this automatically:
- **Scales compute automatically** from near-zero to high load — no manual resizing, no downtime.
- **Pay per Capacity Unit** — at low traffic the cost is minimal.
- **Multi-AZ HA** — writer in one AZ, reader in another, automatic  failover in a minute.
- **6 copies** of data across 3 AZs, self-healing storage.
- **KMS** encryption


### Backups and HA

- Automated backups — The database continuously backs up data and keeps backups for 14 days. If something goes wrong, we can restore from any point during that window.

 - Point-in-time recovery — We can restore the database to any specific moment in time within the 14-day window.

 - Manual snapshots — Before major releases or changes, we create manual backups that we keep for 3 months. These are safety snapshots for big events.

 - High availability — The database writer runs in one availability zone, and a reader runs in another. If the writer goes down, the reader automatically becomes the writer in about 10-15 seconds. This means the database stays available even if an entire data center fails.

 - No disaster recovery for now — We're not setting up cross-region backup yet. For a startup, having multiple availability zones with automated backups is enough. If the business grows and needs cross-region disaster recovery, we can add Aurora Global Database later.


### Access from EKS

- Credentials in AWS Secrets Manager with automatic rotation.
- External Secrets Operator syncs secrets into Kubernetes.

---

## 5. Platform Management — ArgoCD App of Apps

 - ArgoCD is bootstraping via Helm during cluster creation. It then manages: 
 AWS LB Controller, External Secrets Operator, ExternalDNS, Karpenter, Victoria Metrics, Grafana, Loki, Alloy, Argo Rollouts, and the microservices with separate values for dev/staging/prod.

---

## 6. CI/CD Gitlab Pipeline

- GitLab CI pipeline runs automatically on PR to main
   - Tests (unit tests, linting)
   - Build Docker image with commit SHA tag
   - Scan image for vulnerabilities (Trivy)
   - Push image to Amazon ECR with SHA tag

- Gitlab CD job on merge updates GitOps repository
   - Modifies deployment.yaml with new image tag
   - Commits and pushes to main branch
   - Kubernetes pulls the new image from ECR

- Deploy to Staging on tag creation
- Manual approve for Production deployment

---

## 7. Observability

**All monitoring tools deployed via ArgoCD App of Apps:**

- Metrics — Victoria Metrics collects performance data from all pods and nodes

- Dashboards — Grafana displays the metrics in visual dashboards. When thresholds are exceeded, Grafana sends alerts to Slack or PagerDuty

- Logs — Loki collects logs from all containers. Alloy forwards them to S3 for long-term storage

- DNS — ExternalDNS automatically creates DNS records in Route 53 based on Kubernetes ingress annotations

---

## 8. Security Summary

- Edge protection — AWS WAF on CloudFront blocks common web attacks using AWS OWASP managed rules. AWS Shield Standard provides DDoS protection by default.

- Encryption in transit — ACM certificates on CloudFront and the internal ALB ensure all traffic is encrypted with TLS.

- Network isolation — The ALB is internal and only accepts traffic from CloudFront. EKS nodes run in private subnets with no public IPs. Aurora database is in isolated database subnets with no internet access. VPC Endpoints keep AWS service traffic off the public internet.

- Kubernetes API security — EKS has both public and private endpoints. The public endpoint is restricted to VPN CIDR only, so only engineers on the company VPN can access it.

- Pod permissions — Each pod gets an IAM role through IRSA (IAM Roles for Service Accounts), so pods only have permission to access the AWS resources they need.

- Secrets management — Database credentials and API keys are stored in AWS Secrets Manager. The External Secrets Operator automatically syncs them into Kubernetes. Secrets are rotated automatically.

- Image security — Docker images are scanned during CI/CD pipeline with Trivy (fails on critical vulnerabilities). Images are also scanned again when pushed to ECR to catch any new vulnerabilities that appear later.

- Audit and threat detection — CloudTrail logs all AWS API calls. GuardDuty monitors for suspicious activity and potential security threats.

- User access — All team members use IAM Identity Center for single sign-on. MFA is required for everyone.
