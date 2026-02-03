# ============================================================================
# PROVIDER
# Tells Terraform which cloud platform to use and which version of
# the AWS plugin to download. Same concept as the packer {} block.
# Run "terraform init" to download this plugin.
# ============================================================================

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

# Configures the AWS provider with our region
provider "aws" {
  region = var.aws_region
}