locals {
  azs          = slice(data.aws_availability_zones.available.names, 0, 3)
  cluster_name = var.cluster_name != null ? var.cluster_name : "${var.project_name}-${var.environment}"
}
