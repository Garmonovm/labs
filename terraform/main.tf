
module "vpc" {
  source               = "terraform-aws-modules/vpc/aws"
  version              = "6.5.0"
  name                 = "${var.project_name}-vpc"
  cidr                 = var.vpc_cidr
  azs                  = local.azs
  private_subnets      = [for k, v in local.azs : cidrsubnet(var.vpc_cidr, 4, k)]
  public_subnets       = [for k, v in local.azs : cidrsubnet(var.vpc_cidr, 8, k + 48)]
  enable_nat_gateway   = true
  single_nat_gateway   = var.nat_gateway_single
  enable_dns_hostnames = true
  enable_dns_support   = true

  # Tags for Kubernetes and Karpenter
  public_subnet_tags = {
    "kubernetes.io/role/elb" = 1
  }

  private_subnet_tags = {
    "kubernetes.io/role/internal-elb" = 1
    "karpenter.sh/discovery"          = local.cluster_name
  }
}


module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "21.15.1"

  name               = local.cluster_name
  kubernetes_version = var.cluster_version
  # Disable automode
  compute_config = {
    enabled = false
  }
  endpoint_public_access  = true
  endpoint_private_access = true
  vpc_id                  = module.vpc.vpc_id
  subnet_ids              = module.vpc.private_subnets
  addons = {
    coredns    = {}
    kube-proxy = {}
    vpc-cni = {
      before_compute = true
    }
    eks-pod-identity-agent = {
      before_compute = true
    }
  }
  enable_cluster_creator_admin_permissions = true

  access_entries = {
    # Provide additional access to the EKS if required
    eks_admin = {
      principal_arn = var.eks_admin_user
      policy_associations = {
        admin = {
          policy_arn = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
          access_scope = {
            type = "cluster"
          }
        }
      }
    }
  }

  eks_managed_node_groups = {
    karpenter = {
      instance_types = var.system_instance_types
      capacity_type  = var.system_capacity_type

      min_size     = var.system_min_size
      max_size     = var.system_max_size
      desired_size = var.system_desired_size

      # Only Addons will be scheduled on this node group, Karpenter will manage the rest
      taints = {
        addons = {
          key    = "CriticalAddonsOnly"
          value  = "true"
          effect = "NO_SCHEDULE"
        }
      }
    }
  }

  # Tag for security group. At least one SG should have tag
  node_security_group_tags = {
    "karpenter.sh/discovery" = local.cluster_name
  }
}

module "eks_blueprints_addons" {
  source  = "aws-ia/eks-blueprints-addons/aws"
  version = "1.22"

  cluster_name      = module.eks.cluster_name
  cluster_endpoint  = module.eks.cluster_endpoint
  cluster_version   = module.eks.cluster_version
  oidc_provider_arn = module.eks.oidc_provider_arn

  #enable_karpenter = true # by default installing image 0.37 for v1.22 support only EKS 1.30. Specify version "21.15.1"
  #chart_version = "21.15.1"
  # Installing via helm.

  enable_aws_load_balancer_controller = false
  aws_load_balancer_controller = {
    values = [
      yamlencode({
        clusterName = module.eks.cluster_name
        vpcId       = module.vpc.vpc_id
        tolerations = [
          {
            key      = "CriticalAddonsOnly"
            operator = "Equal"
            value    = "true"
            effect   = "NoSchedule"
          }
        ]
      })
    ]
  }
}

module "karpenter" {
  source  = "terraform-aws-modules/eks/aws//modules/karpenter"
  version = "21.15.1"

  cluster_name                    = module.eks.cluster_name
  create_pod_identity_association = true

  # Attach additional IAM policies to the Karpenter node IAM role
  node_iam_role_additional_policies = {
    AmazonSSMManagedInstanceCore = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
  }
}

resource "helm_release" "karpenter" {
  namespace           = "kube-system"
  name                = "karpenter"
  repository          = "oci://public.ecr.aws/karpenter"
  repository_username = data.aws_ecrpublic_authorization_token.token.user_name
  repository_password = data.aws_ecrpublic_authorization_token.token.password
  chart               = "karpenter"
  version             = "1.9.0"
  wait                = false


  # replicas: 1 #! NOTE: use 2 replicas for production, 1 is enough for lab
  values = [
    <<-EOT
    serviceAccount:
      name: ${module.karpenter.service_account}
    settings:
      clusterName: ${module.eks.cluster_name}
      clusterEndpoint: ${module.eks.cluster_endpoint}
      interruptionQueue: ${module.karpenter.queue_name}
    EOT
  ]
}
