data "aws_availability_zones" "available" {
  state = "available"
}

data "aws_caller_identity" "current" {}

data "aws_ecrpublic_authorization_token" "token" {
  region = "us-east-1"
}
