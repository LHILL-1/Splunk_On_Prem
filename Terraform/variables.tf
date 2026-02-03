# ============================================================================
# VARIABLES
# All the settings for our deployment in one place.
# These get referenced throughout the other files as var.name
# ============================================================================

# --------------------------------------------------------------------------
# Region and Networking
# --------------------------------------------------------------------------

variable "aws_region" {
  description = "AWS region to deploy into"
  type        = string
  default     = "eu-west-2"
}

# CIDR = a way to define a range of IP addresses
# 10.0.0.0/16 gives us 65,536 IPs (10.0.0.0 to 10.0.255.255)
variable "vpc_cidr" {
  description = "CIDR block for the VPC"
  type        = string
  default     = "10.0.0.0/16"
}

# A smaller range inside the VPC for our instances
# 10.0.1.0/24 gives us 256 IPs (10.0.1.0 to 10.0.1.255)
# More than enough for 7 instances
variable "subnet_cidr" {
  description = "CIDR block for the subnet"
  type        = string
  default     = "10.0.1.0/24"
}

variable "availability_zone" {
  description = "AZ to deploy into"
  type        = string
  default     = "eu-west-2a"
}

# --------------------------------------------------------------------------
# Instance Configuration
# --------------------------------------------------------------------------

# The AMI we just built with Packer — no default because it changes
# every time you rebuild. You MUST provide this.
variable "splunk_ami_id" {
  description = "AMI ID from the Packer build"
  type        = string
}

# Your EC2 key pair name — needed for SSH access
variable "key_name" {
  description = "Name of the EC2 key pair for SSH access"
  type        = string
}

# Your public IP — security groups will ONLY allow access from this IP
# Find yours: curl -s https://checkip.amazonaws.com
variable "my_ip" {
  description = "Your public IP for SSH/Web access (e.g. 203.0.113.50/32)"
  type        = string
}

# --------------------------------------------------------------------------
# Splunk Configuration
# --------------------------------------------------------------------------

# Must match what was set in the Packer build
variable "splunk_admin_password" {
  description = "Splunk admin password"
  type        = string
  sensitive   = true
}

# Shared secret for indexer clustering — all cluster members need this
# to authenticate with each other
variable "cluster_secret" {
  description = "Shared secret for indexer clustering"
  type        = string
  sensitive   = true
}

# --------------------------------------------------------------------------
# Instance Sizing — kept small for budget
# t3.small  = 2 vCPU, 2 GB RAM  (~$15/month)
# t3.medium = 2 vCPU, 4 GB RAM  (~$30/month)
# --------------------------------------------------------------------------

variable "indexer_instance_type" {
  description = "EC2 instance type for indexers"
  type        = string
  default     = "t3.medium"
}

variable "search_head_instance_type" {
  description = "EC2 instance type for search head"
  type        = string
  default     = "t3.medium"
}

variable "infra_instance_type" {
  description = "EC2 instance type for LM, DS, CM"
  type        = string
  default     = "t3.small"
}

# --------------------------------------------------------------------------
# Storage — minimal for PoC
# gp3 at 10-15 GB is pennies per month when stopped
# --------------------------------------------------------------------------

variable "indexer_volume_size" {
  description = "EBS volume size in GB for indexers"
  type        = number
  default     = 15
}

variable "default_volume_size" {
  description = "EBS volume size in GB for non-indexer instances"
  type        = number
  default     = 10
}