 # ============================================================================
# EC2 INSTANCES — All 6 Splunk Components
#
# Each instance uses the golden AMI (Splunk pre-installed, THP disabled)
# and a user_data script to configure its specific role on first boot.
#
# user_data = a script that AWS runs automatically when an instance
# launches for the first time. Think of it as "setup instructions
# left on the desk for the new employee."
# ============================================================================

locals {
  common_tags = {
    Project     = "SplunkPoC"
    ManagedBy   = "Terraform"
    Application = "Splunk"
    Version     = "9.1.2"
  }
}

# ==========================================================================
# 1. LICENSE MANAGER + DEPLOYMENT SERVER (Combined)
# Two roles on one host:
#   - License Manager: Tracks data ingestion, all other instances validate here
#   - Deployment Server: Pushes configs and apps to other Splunk instances
#
# All other 5 instances point to this one for license validation.
# If this goes down, Splunk keeps working for 72 hours then starts
# showing warnings (but doesn't stop).
# ==========================================================================
resource "aws_instance" "license_manager" {
  ami                    = var.splunk_ami_id
  instance_type          = var.infra_instance_type
  key_name               = var.key_name
  subnet_id              = aws_subnet.splunk.id
  vpc_security_group_ids = [
    aws_security_group.splunk_internal.id,
    aws_security_group.splunk_external.id
  ]

  root_block_device {
    volume_size = var.default_volume_size
    volume_type = "gp3"
  }

  user_data = base64encode(<<-USERDATA
    #!/bin/bash
    set -e

    SPLUNK_HOME="/opt/splunk"

    hostnamectl set-hostname splunk-lm-ds

    # Configure both License Manager and Deployment Server roles
    cat > $SPLUNK_HOME/etc/system/local/server.conf <<'SPLUNKCONF'
    [general]
    serverName = splunk-lm-ds

    [lmpool:auto_generated_pool_enterprise]
    description = auto_generated_pool_enterprise
    quota = MAX
    slaves = *
    stack_id = enterprise
    SPLUNKCONF

    # Create deployment-apps directory for Deployment Server functionality
    mkdir -p $SPLUNK_HOME/etc/deployment-apps

    chown -R splunk:splunk $SPLUNK_HOME/etc/system/local/
    chown -R splunk:splunk $SPLUNK_HOME/etc/deployment-apps/
    systemctl start Splunkd
  USERDATA
  )

  tags = merge(local.common_tags, {
    Name = "splunk-lm-ds"
    Role = "license-manager-deployment-server"
  })
}

# ==========================================================================
# 2. CLUSTER MANAGER
# The warehouse supervisor. Tells indexers:
#   - How many copies of data to keep (replication_factor = 2)
#   - How many copies should be searchable (search_factor = 2)
#   - Monitors indexer health and rebalances if one goes down
#
# This is NOT where data is stored — it just manages the indexers.
# ==========================================================================
resource "aws_instance" "cluster_manager" {
  ami                    = var.splunk_ami_id
  instance_type          = var.infra_instance_type
  key_name               = var.key_name
  subnet_id              = aws_subnet.splunk.id
  vpc_security_group_ids = [
    aws_security_group.splunk_internal.id,
    aws_security_group.splunk_external.id
  ]

  root_block_device {
    volume_size = var.default_volume_size
    volume_type = "gp3"
  }

  user_data = base64encode(<<-USERDATA
    #!/bin/bash
    set -e

    SPLUNK_HOME="/opt/splunk"
    LM_IP="${aws_instance.license_manager.private_ip}"
    CLUSTER_SECRET="${var.cluster_secret}"

    hostnamectl set-hostname splunk-cm

    cat > $SPLUNK_HOME/etc/system/local/server.conf <<SPLUNKCONF
    [general]
    serverName = splunk-cm

    [clustering]
    mode = manager
    replication_factor = 2
    search_factor = 2
    pass4SymmKey = $CLUSTER_SECRET
    cluster_label = idxcluster1

    [license]
    master_uri = https://$LM_IP:8089
    SPLUNKCONF

    chown -R splunk:splunk $SPLUNK_HOME/etc/system/local/
    systemctl start Splunkd
  USERDATA
  )

  tags = merge(local.common_tags, {
    Name = "splunk-cm"
    Role = "cluster-manager"
  })

  depends_on = [aws_instance.license_manager]
}
# ==========================================================================
# 3. INDEXERS (x3)
# The warehouses. These store and index all your data.
# With RF=2 and 3 indexers, every piece of data lives on 2 of the 3.
# If one indexer dies, you still have all data on the other 2.
#
# count = 3 tells Terraform "create 3 of these"
# count.index gives us 0, 1, 2 — we add 1 to get idx1, idx2, idx3
# ==========================================================================
resource "aws_instance" "indexer" {
  count = 3

  ami                    = var.splunk_ami_id
  instance_type          = var.indexer_instance_type
  key_name               = var.key_name
  subnet_id              = aws_subnet.splunk.id
  vpc_security_group_ids = [
    aws_security_group.splunk_internal.id,
    aws_security_group.splunk_external.id
  ]

  root_block_device {
    volume_size = var.indexer_volume_size
    volume_type = "gp3"
  }

  user_data = base64encode(<<-USERDATA
    #!/bin/bash
    set -e

    SPLUNK_HOME="/opt/splunk"
    IDX_NUM="${count.index + 1}"
    CM_IP="${aws_instance.cluster_manager.private_ip}"
    LM_IP="${aws_instance.license_manager.private_ip}"
    CLUSTER_SECRET="${var.cluster_secret}"

    hostnamectl set-hostname splunk-idx$IDX_NUM

    cat > $SPLUNK_HOME/etc/system/local/server.conf <<SPLUNKCONF
    [general]
    serverName = splunk-idx$IDX_NUM

    [clustering]
    mode = peer
    manager_uri = https://$CM_IP:8089
    pass4SymmKey = $CLUSTER_SECRET

    [replication_port://9887]

    [license]
    master_uri = https://$LM_IP:8089
    SPLUNKCONF

    cat > $SPLUNK_HOME/etc/system/local/inputs.conf <<SPLUNKCONF
    [splunktcp://9997]
    disabled = false
    SPLUNKCONF

    chown -R splunk:splunk $SPLUNK_HOME/etc/system/local/
    systemctl start Splunkd
  USERDATA
  )

  tags = merge(local.common_tags, {
    Name = "splunk-idx${count.index + 1}"
    Role = "indexer"
  })

  depends_on = [aws_instance.cluster_manager]
}
# ==========================================================================
# 4. SEARCH HEAD
# The front desk. This is where users log in, run searches, and
# view dashboards. It doesn't store data — it asks the indexers
# for results and combines them.
#
# This is the only instance most users will ever see.
# ==========================================================================
resource "aws_instance" "search_head" {
  ami                    = var.splunk_ami_id
  instance_type          = var.search_head_instance_type
  key_name               = var.key_name
  subnet_id              = aws_subnet.splunk.id
  vpc_security_group_ids = [
    aws_security_group.splunk_internal.id,
    aws_security_group.splunk_external.id
  ]

  root_block_device {
    volume_size = var.default_volume_size
    volume_type = "gp3"
  }

  user_data = base64encode(<<-USERDATA
    #!/bin/bash
    set -e

    SPLUNK_HOME="/opt/splunk"
    CM_IP="${aws_instance.cluster_manager.private_ip}"
    LM_IP="${aws_instance.license_manager.private_ip}"
    CLUSTER_SECRET="${var.cluster_secret}"

    hostnamectl set-hostname splunk-sh

    cat > $SPLUNK_HOME/etc/system/local/server.conf <<SPLUNKCONF
    [general]
    serverName = splunk-sh

    [clustering]
    mode = searchhead
    manager_uri = https://$CM_IP:8089
    pass4SymmKey = $CLUSTER_SECRET

    [license]
    master_uri = https://$LM_IP:8089
    SPLUNKCONF

    chown -R splunk:splunk $SPLUNK_HOME/etc/system/local/
    systemctl start Splunkd
  USERDATA
  )

  tags = merge(local.common_tags, {
    Name = "splunk-sh"
    Role = "search-head"
  })

  depends_on = [aws_instance.cluster_manager]
}