# ============================================================================
# OUTPUTS
# After "terraform apply" finishes, these values get printed to your screen.
# You can also retrieve them anytime with "terraform output"
#
# Think of this as the receipt you get after building everything —
# all the IPs and URLs you need to access your lab.
# ============================================================================


# --------------------------------------------------------------------------
# License Manager + Deployment Server (Combined)
# --------------------------------------------------------------------------
output "license_manager_public_ip" {
  description = "License Manager + Deployment Server public IP"
  value       = aws_instance.license_manager.public_ip
}

output "license_manager_private_ip" {
  description = "License Manager + Deployment Server private IP"
  value       = aws_instance.license_manager.private_ip
}


# --------------------------------------------------------------------------
# Cluster Manager
# --------------------------------------------------------------------------
output "cluster_manager_public_ip" {
  description = "Cluster Manager public IP"
  value       = aws_instance.cluster_manager.public_ip
}

output "cluster_manager_private_ip" {
  description = "Cluster Manager private IP"
  value       = aws_instance.cluster_manager.private_ip
}

output "cluster_manager_web" {
  description = "Cluster Manager Web UI"
  value       = "http://${aws_instance.cluster_manager.public_ip}:8000"
}


# --------------------------------------------------------------------------
# Indexers
# The [*] means "get this value from ALL 3 instances"
# Returns a list like ["10.0.1.10", "10.0.1.11", "10.0.1.12"]
# --------------------------------------------------------------------------
output "indexer_public_ips" {
  description = "Indexer public IPs"
  value       = aws_instance.indexer[*].public_ip
}

output "indexer_private_ips" {
  description = "Indexer private IPs"
  value       = aws_instance.indexer[*].private_ip
}


# --------------------------------------------------------------------------
# Search Head — This is the main one you'll use
# --------------------------------------------------------------------------
output "search_head_public_ip" {
  description = "Search Head public IP"
  value       = aws_instance.search_head.public_ip
}

output "search_head_private_ip" {
  description = "Search Head private IP"
  value       = aws_instance.search_head.private_ip
}

output "search_head_web" {
  description = "Search Head Web UI — this is your main URL"
  value       = "http://${aws_instance.search_head.public_ip}:8000"
}


# --------------------------------------------------------------------------
# Quick reference — all private IPs in one place
# Useful for /etc/hosts or just keeping track
# --------------------------------------------------------------------------
output "all_private_ips" {
  description = "All instance private IPs"
  value = {
    "splunk-lm-ds" = aws_instance.license_manager.private_ip
    "splunk-cm"    = aws_instance.cluster_manager.private_ip
    "splunk-idx1"  = aws_instance.indexer[0].private_ip
    "splunk-idx2"  = aws_instance.indexer[1].private_ip
    "splunk-idx3"  = aws_instance.indexer[2].private_ip
    "splunk-sh"    = aws_instance.search_head.private_ip
  }
}