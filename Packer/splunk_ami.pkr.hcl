##############################################################################
# Packer Template — Splunk 9.1.2 Golden AMI
#
# This file tells Packer how to build a reusable Amazon Machine Image (AMI)
# with Splunk pre-installed, THP disabled, and ulimits configured.
#
# Usage:
#   packer init .
#   packer build -var 'splunk_admin_password=YourPass!' .
##############################################################################


# ============================================================================
# SECTION 1 — REQUIRED PLUGINS
# Packer is a generic tool. This tells it to download the Amazon plugin
# so it knows how to talk to AWS (launch EC2, create AMIs, etc.)
# Run "packer init ." to download this plugin.
# ============================================================================
packer {
  required_plugins {
    amazon = {
      version = ">= 1.2.0"
      source  = "github.com/hashicorp/amazon"
    }
  }
}


# ============================================================================
# SECTION 2 — VARIABLES
# Settings we can change without editing the main code.
# ${var.name} is how we reference these later in the file.
# ============================================================================

# AWS region where the AMI will be built
variable "aws_region" {
  type    = string
  default = "eu-west-2"
}

# Instance type for the TEMPORARY build instance (not final servers)
variable "instance_type" {
  type    = string
  default = "t3.medium"
}

# Splunk version — used to build the download URL
variable "splunk_version" {
  type    = string
  default = "9.1.2"
}

# Splunk build hash — every release has a unique hash
# Together with version, forms: download.splunk.com/.../9.1.2/.../splunk-9.1.2-b6b9c8185839-...
variable "splunk_build" {
  type    = string
  default = "b6b9c8185839"
}

# Admin password — no default so it must be provided at runtime
# "sensitive = true" prevents it from appearing in logs or terminal output
variable "splunk_admin_password" {
  type      = string
  sensitive = true
}


# ============================================================================
# SECTION 3 — SOURCE
# Defines WHAT we're starting from — the base image and build settings.
# Think of this as choosing the base pizza before adding toppings.
# ============================================================================
source "amazon-ebs" "splunk" {

  # Name for the finished AMI — {{timestamp}} ensures unique names on rebuilds
  ami_name      = "splunk-enterprise-${var.splunk_version}-{{timestamp}}"
  instance_type = var.instance_type
  region        = var.aws_region

  # Instead of hardcoding an AMI ID (which changes per region), this
  # automatically finds the latest Amazon Linux 2023 AMI.
  # Owner 137112412989 = Amazon's official AWS account
  source_ami_filter {
    filters = {
      name                = "al2023-ami-2023.*-x86_64"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    owners      = ["137112412989"]
    most_recent = true
  }

  # Amazon Linux uses ec2-user as the default SSH user
  ssh_username = "ec2-user"

  # Use gp3 storage — 20% cheaper than gp2, better baseline IOPS for free
  launch_block_device_mappings {
    device_name           = "/dev/xvda"
    volume_size           = 10
    volume_type           = "gp3"
    delete_on_termination = true
  }

  # Tags on the finished AMI so we can find it in the AWS console
  tags = {
    Name    = "Splunk-Enterprise-${var.splunk_version}"
    Builder = "Packer"
  }
}


# ============================================================================
# SECTION 4 — BUILD
# The actual install steps. Packer SSHs into the temp instance and runs
# each provisioner block in order, top to bottom.
# If any step fails, the build stops and the temp instance is terminated.
# ============================================================================
build {
  sources = ["source.amazon-ebs.splunk"]

  # --------------------------------------------------------------------------
  # STEP 1 — Update OS and install tools
  # Uses dnf (not yum) because Amazon Linux 2023 uses dnf.
  # We skip "curl" because AL2023 ships with curl-minimal which conflicts.
  # --------------------------------------------------------------------------
  provisioner "shell" {
    inline = [
      "sudo dnf update -y",
      "sudo dnf install -y wget net-tools bind-utils jq"
    ]
  }

  # --------------------------------------------------------------------------
  # STEP 2 — Disable Transparent Huge Pages (THP)
  # THP makes memory pages 512x bigger (4KB to 2MB). Sounds good but causes
  # memory fragmentation and latency spikes for Splunk.
  # Splunk docs say: TURN IT OFF.
  #
  # Creates a systemd service that runs on every boot BEFORE Splunk starts,
  # writing "never" to the kernel THP settings.
  # --------------------------------------------------------------------------
  provisioner "shell" {
    inline = [
      "sudo tee /etc/systemd/system/disable-thp.service > /dev/null <<'EOF'",
      "[Unit]",
      "Description=Disable Transparent Huge Pages (THP)",
      "DefaultDependencies=no",
      "After=sysinit.target local-fs.target",
      "Before=splunk.service",
      "",
      "[Service]",
      "Type=oneshot",
      "ExecStart=/bin/sh -c 'echo never > /sys/kernel/mm/transparent_hugepage/enabled && echo never > /sys/kernel/mm/transparent_hugepage/defrag'",
      "RemainAfterExit=yes",
      "",
      "[Install]",
      "WantedBy=multi-user.target",
      "EOF",
      "sudo systemctl daemon-reload",
      "sudo systemctl enable disable-thp.service",
      "sudo systemctl start disable-thp.service",
      "cat /sys/kernel/mm/transparent_hugepage/enabled"
    ]
  }

  # --------------------------------------------------------------------------
  # STEP 3 — Set ulimits for the splunk user
  # Splunk opens thousands of files and processes. Linux default is ~1024.
  # Without raising these limits, Splunk will crash under load.
  #   nofile = max open files (65535)
  #   nproc  = max processes  (20480)
  # The 99- prefix means this file loads last, overriding earlier configs.
  # --------------------------------------------------------------------------
  provisioner "shell" {
    inline = [
      "sudo tee /etc/security/limits.d/99-splunk.conf > /dev/null <<'EOF'",
      "splunk soft nofile 65535",
      "splunk hard nofile 65535",
      "splunk soft nproc  20480",
      "splunk hard nproc  20480",
      "EOF"
    ]
  }

  # --------------------------------------------------------------------------
  # STEP 4 — Create dedicated splunk user
  # Best practice: never run Splunk as root.
  #   -f        = don't error if group already exists
  #   -m        = create home directory
  #   -g splunk = put in the splunk group
  #   || true   = don't fail the build if user already exists
  # --------------------------------------------------------------------------
  provisioner "shell" {
    inline = [
      "sudo groupadd -f splunk",
      "sudo useradd -m -g splunk -s /bin/bash splunk || true"
    ]
  }

  # --------------------------------------------------------------------------
  # STEP 5 — Download and install Splunk 9.1.2
  # The variables build the full download URL automatically:
  #   https://download.splunk.com/products/splunk/releases/9.1.2/linux/
  #   splunk-9.1.2-b6b9c8185839-Linux-x86_64.tgz
  #
  # Extracts to /opt/splunk and sets ownership to the splunk user.
  # Deletes the tarball to keep the AMI small.
  # --------------------------------------------------------------------------
  provisioner "shell" {
    inline = [
      "cd /tmp",
      "wget -O splunk-${var.splunk_version}-${var.splunk_build}-Linux-x86_64.tgz 'https://download.splunk.com/products/splunk/releases/${var.splunk_version}/linux/splunk-${var.splunk_version}-${var.splunk_build}-Linux-x86_64.tgz'",
      "sudo tar -xzf splunk-${var.splunk_version}-${var.splunk_build}-Linux-x86_64.tgz -C /opt",
      "sudo chown -R splunk:splunk /opt/splunk",
      "rm -f /tmp/splunk-*.tgz"
    ]
  }

  # --------------------------------------------------------------------------
  # STEP 6 — First start then stop
  # Splunk requires accepting the license on first run and setting an admin
  # password. We start it (initialises everything), then immediately stop it.
  # Every instance cloned from this AMI will already have the license accepted.
  # The password comes from the sensitive variable — won't appear in logs.
  # --------------------------------------------------------------------------
  provisioner "shell" {
    inline = [
      "sudo -u splunk /opt/splunk/bin/splunk start --accept-license --answer-yes --seed-passwd '${var.splunk_admin_password}'",
      "sudo -u splunk /opt/splunk/bin/splunk stop"
    ]
  }

  # --------------------------------------------------------------------------
  # STEP 7 — Enable boot-start via systemd
  # Creates a systemd service so Splunk starts automatically on boot.
  #   -user splunk       = runs as splunk user, not root
  #   -systemd-managed 1 = use systemd (modern) instead of init.d (legacy)
  # After this, "systemctl start Splunkd" works.
  # --------------------------------------------------------------------------
  provisioner "shell" {
    inline = [
      "sudo /opt/splunk/bin/splunk enable boot-start -user splunk -systemd-managed 1"
    ]
  }

  # --------------------------------------------------------------------------
  # STEP 8 — Clean instance-specific data
  # CRITICAL: Splunk generates unique IDs (GUID, server name) on first start.
  # If we left these in the AMI, all 7 instances would have the SAME identity
  # and the cluster would break. Deleting these forces each instance to
  # generate fresh unique IDs on its first boot.
  #
  # We KEEP splunk.secret — this is the encryption key used for passwords
  # and SSL certs. All instances need the same one so they can decrypt
  # shared configs (like pass4SymmKey for clustering).
  # --------------------------------------------------------------------------
  provisioner "shell" {
    inline = [
      "sudo rm -f /opt/splunk/etc/system/local/server.conf",
      "sudo rm -f /opt/splunk/etc/instance.cfg"
    ]
  }

  # --------------------------------------------------------------------------
  # STEP 9 — Final cleanup
  # Clean package cache to make the AMI smaller.
  # --------------------------------------------------------------------------
  provisioner "shell" {
    inline = [
      "sudo dnf clean all",
      "sudo rm -rf /tmp/*"
    ]
  }
}
###### Run this with the pass to bakee!!  packer build -var 'splunk_admin_password=Ch@ngeMe123!' .####