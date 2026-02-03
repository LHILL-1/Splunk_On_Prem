# ============================================================================
# NETWORKING
# Creates the VPC, subnet, internet access, and firewall rules.
# Think of this as building the office before putting computers in it.
# ============================================================================


# --------------------------------------------------------------------------
# VPC — Your private network in AWS
# All 7 Splunk instances will live inside this.
# enable_dns_support + hostnames = instances can resolve each other by name
# --------------------------------------------------------------------------
resource "aws_vpc" "splunk" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = { Name = "splunk-vpc" }
}


# --------------------------------------------------------------------------
# INTERNET GATEWAY — The door to the internet
# Without this, nothing in the VPC can reach the outside world.
# Packer needs it to download Splunk, you need it to access Splunk Web.
# --------------------------------------------------------------------------
resource "aws_internet_gateway" "splunk" {
  vpc_id = aws_vpc.splunk.id
  tags   = { Name = "splunk-igw" }
}


# --------------------------------------------------------------------------
# SUBNET — A section of IPs inside the VPC
# map_public_ip_on_launch = instances automatically get a public IP
# --------------------------------------------------------------------------
resource "aws_subnet" "splunk" {
  vpc_id                  = aws_vpc.splunk.id
  cidr_block              = var.subnet_cidr
  availability_zone       = var.availability_zone
  map_public_ip_on_launch = true

  tags = { Name = "splunk-subnet" }
}


# --------------------------------------------------------------------------
# ROUTE TABLE — Traffic rules
# This rule says: "anything going to 0.0.0.0/0 (the internet),
# send it through the internet gateway"
# Without this, instances have no route to the outside world.
# --------------------------------------------------------------------------
resource "aws_route_table" "splunk" {
  vpc_id = aws_vpc.splunk.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.splunk.id
  }

  tags = { Name = "splunk-rt" }
}

# Links the route table to our subnet
# Without this association, the subnet uses the default route table (no internet)
resource "aws_route_table_association" "splunk" {
  subnet_id      = aws_subnet.splunk.id
  route_table_id = aws_route_table.splunk.id
}


# --------------------------------------------------------------------------
# SECURITY GROUP — Splunk internal communication
# Controls traffic BETWEEN Splunk instances inside the VPC.
# Only allows specific Splunk ports from within our VPC CIDR.
# --------------------------------------------------------------------------
resource "aws_security_group" "splunk_internal" {
  name        = "splunk-internal"
  description = "Splunk inter-component communication"
  vpc_id      = aws_vpc.splunk.id

  # Port 8089 — splunkd REST API / management port
  # Every Splunk instance uses this to talk to every other one
  # Cluster Manager → Indexers, Search Head → Cluster Manager, etc.
  ingress {
    description = "Splunk mgmt"
    from_port   = 8089
    to_port     = 8089
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  # Port 9997 — Data receiving
  # Forwarders send data to indexers on this port
  ingress {
    description = "Splunk data receiving"
    from_port   = 9997
    to_port     = 9997
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  # Port 9887 — Indexer replication
  # Indexers copy data between each other for redundancy (RF=2)
  ingress {
    description = "Indexer replication"
    from_port   = 9887
    to_port     = 9887
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  # Port 8191 — KV Store
  # Used by search heads for app data storage
  ingress {
    description = "KV Store"
    from_port   = 8191
    to_port     = 8191
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr]
  }

  # Allow all outbound traffic
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "splunk-internal-sg" }
}


# --------------------------------------------------------------------------
# SECURITY GROUP — External access (YOU)
# Only allows SSH and Splunk Web from YOUR IP address.
# This is your firewall — nobody else on the internet can reach these ports.
# --------------------------------------------------------------------------
resource "aws_security_group" "splunk_external" {
  name        = "splunk-external"
  description = "SSH and Splunk Web access from admin IP"
  vpc_id      = aws_vpc.splunk.id

  # Port 22 — SSH
  ingress {
    description = "SSH"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.my_ip]
  }

  # Port 8000 — Splunk Web UI
  ingress {
    description = "Splunk Web"
    from_port   = 8000
    to_port     = 8000
    protocol    = "tcp"
    cidr_blocks = [var.my_ip]
  }

  # Allow all outbound
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = { Name = "splunk-external-sg" }
}