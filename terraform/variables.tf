variable "region" {
  description = "AWS region"
  type        = string
  default     = "eu-central-1"
}

variable "environment" {
  description = "Environment name"
  type        = string
  default     = "dev"
}

variable "cluster_name" {
  description = "Name of the EKS cluster"
  type        = string
  default     = null
}

variable "cluster_version" {
  description = "Kubernetes version for the EKS cluster"
  type        = string
  default     = "1.35"
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC"
  type        = string
  default     = "10.0.0.0/16"
}

variable "project_name" {
  description = "Name of the project"
  type        = string
  default     = "allflex"
}

variable "nat_gateway_single" {
  description = "Whether to use a single NAT gateway"
  type        = bool
  default     = true
}

variable "system_instance_types" {
  description = "Instance types for the system node group"
  type        = list(string)
  default     = ["t3a.medium"]
}

variable "system_capacity_type" {
  description = "Capacity type for the system node group"
  type        = string
  default     = "ON_DEMAND"
}

variable "system_min_size" {
  description = "Minimum size of the system node group"
  type        = number
  default     = 2
}

variable "system_max_size" {
  description = "Maximum size of the system node group"
  type        = number
  default     = 3
}

variable "system_desired_size" {
  description = "Desired size of the system node group"
  type        = number
  default     = 2
}

variable "assume_role_arn" {
  description = "The ARN of the IAM role for Terraform to assume"
  type        = string
}

variable "eks_admin_user" {
  description = "eks admin user"
  type        = string
  default     = null
}
