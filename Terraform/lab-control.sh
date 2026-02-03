#!/bin/bash
# ============================================================================
# lab-control.sh — Manage your Splunk PoC lab
#
# Usage:
#   ./lab-control.sh stop          Stop all instances (saves money)
#   ./lab-control.sh start         Start all instances back up
#   ./lab-control.sh status        Check what's running
#   ./lab-control.sh update-ip     Update security group with your current IP
#   ./lab-control.sh costs         Show running costs estimate
#   ./lab-control.sh ssh <role>    SSH into a specific instance
#                                  roles: lm-ds, cm, idx1, idx2, idx3, sh
# ============================================================================

ACTION=$1
TAG_KEY="Project"
TAG_VALUE="SplunkPoC"
REGION="eu-west-2"
KEY_PATH="~/.ssh/splunk-lab.pem"

# Get all instance IDs with our tag
get_instance_ids() {
  aws ec2 describe-instances \
    --region $REGION \
    --filters "Name=tag:${TAG_KEY},Values=${TAG_VALUE}" \
               "Name=instance-state-name,Values=running,stopped" \
    --query 'Reservations[].Instances[].InstanceId' \
    --output text
}

case $ACTION in

  # --------------------------------------------------------------------------
  # STOP — Shuts down all instances. You only pay for EBS storage (~$7/month)
  # --------------------------------------------------------------------------
  stop)
    INSTANCE_IDS=$(get_instance_ids)
    if [ -z "$INSTANCE_IDS" ]; then
      echo "No SplunkPoC instances found."
      exit 1
    fi
    echo "Stopping all SplunkPoC instances..."
    aws ec2 stop-instances --region $REGION --instance-ids $INSTANCE_IDS
    echo ""
    echo "Done. You're only paying for EBS storage now (~\$7/month)."
    echo "Run './lab-control.sh start' to fire them back up."
    ;;

  # --------------------------------------------------------------------------
  # START — Boots all instances back up. Takes ~2 min for Splunk to come up.
  # Public IPs will change — use 'status' to see new IPs.
  # --------------------------------------------------------------------------
  start)
    INSTANCE_IDS=$(get_instance_ids)
    if [ -z "$INSTANCE_IDS" ]; then
      echo "No SplunkPoC instances found."
      exit 1
    fi
    echo "Starting all SplunkPoC instances..."
    aws ec2 start-instances --region $REGION --instance-ids $INSTANCE_IDS
    echo ""
    echo "Done. Wait ~2 minutes for Splunk to come up."
    echo "Public IPs will change! Run './lab-control.sh status' for new IPs."
    echo "Don't forget to run './lab-control.sh update-ip' if needed."
    ;;

  # --------------------------------------------------------------------------
  # STATUS — Shows all instances, their state, and public IPs
  # --------------------------------------------------------------------------
  status)
    echo "SplunkPoC instance status:"
    echo ""
    aws ec2 describe-instances \
      --region $REGION \
      --filters "Name=tag:${TAG_KEY},Values=${TAG_VALUE}" \
      --query 'Reservations[].Instances[].{Name:Tags[?Key==`Name`].Value|[0],State:State.Name,PublicIP:PublicIpAddress,PrivateIP:PrivateIpAddress,Type:InstanceType}' \
      --output table
    ;;

  # --------------------------------------------------------------------------
  # UPDATE-IP — Updates security groups with your current public IP
  # Use this when your home IP changes and you get locked out
  # --------------------------------------------------------------------------
  update-ip)
    NEW_IP=$(curl -s https://checkip.amazonaws.com)
    echo "Your current public IP: $NEW_IP"
    echo ""

    # Find the external security group
    SG_ID=$(aws ec2 describe-security-groups \
      --region $REGION \
      --filters "Name=group-name,Values=splunk-external" \
      --query 'SecurityGroups[0].GroupId' \
      --output text)

    if [ "$SG_ID" == "None" ] || [ -z "$SG_ID" ]; then
      echo "Error: Could not find splunk-external security group."
      exit 1
    fi

    echo "Found security group: $SG_ID"

    # Remove ALL existing SSH and Splunk Web rules
    # (this clears any old IPs)
    OLD_CIDRS=$(aws ec2 describe-security-groups \
      --region $REGION \
      --group-ids $SG_ID \
      --query 'SecurityGroups[0].IpPermissions[?FromPort==`22`].IpRanges[].CidrIp' \
      --output text)

    for OLD_CIDR in $OLD_CIDRS; do
      echo "Removing old SSH rule: $OLD_CIDR"
      aws ec2 revoke-security-group-ingress \
        --region $REGION \
        --group-id $SG_ID \
        --protocol tcp --port 22 --cidr $OLD_CIDR 2>/dev/null

      echo "Removing old Splunk Web rule: $OLD_CIDR"
      aws ec2 revoke-security-group-ingress \
        --region $REGION \
        --group-id $SG_ID \
        --protocol tcp --port 8000 --cidr $OLD_CIDR 2>/dev/null
    done

    # Add new rules with current IP
    echo "Adding SSH access for: $NEW_IP/32"
    aws ec2 authorize-security-group-ingress \
      --region $REGION \
      --group-id $SG_ID \
      --protocol tcp --port 22 --cidr "$NEW_IP/32"

    echo "Adding Splunk Web access for: $NEW_IP/32"
    aws ec2 authorize-security-group-ingress \
      --region $REGION \
      --group-id $SG_ID \
      --protocol tcp --port 8000 --cidr "$NEW_IP/32"

    echo ""
    echo "Done! You can now SSH and access Splunk Web from $NEW_IP"
    ;;

  # --------------------------------------------------------------------------
  # COSTS — Rough estimate of what's running right now
  # --------------------------------------------------------------------------
  costs)
    echo "Current running instances:"
    echo ""

    RUNNING=$(aws ec2 describe-instances \
      --region $REGION \
      --filters "Name=tag:${TAG_KEY},Values=${TAG_VALUE}" \
                 "Name=instance-state-name,Values=running" \
      --query 'Reservations[].Instances[].[Tags[?Key==`Name`].Value|[0],InstanceType]' \
      --output text)

    if [ -z "$RUNNING" ]; then
      echo "No instances running."
      echo "EBS storage cost while stopped: ~\$7/month"
      exit 0
    fi

    echo "$RUNNING"
    echo ""

    # Count instance types
    SMALL_COUNT=$(echo "$RUNNING" | grep -c "t3.small" || true)
    MEDIUM_COUNT=$(echo "$RUNNING" | grep -c "t3.medium" || true)

    HOURLY_COST=$(echo "scale=3; ($SMALL_COUNT * 0.0208) + ($MEDIUM_COUNT * 0.0416)" | bc)
    DAILY_COST=$(echo "scale=2; $HOURLY_COST * 24" | bc)
    MONTHLY_COST=$(echo "scale=2; $HOURLY_COST * 720" | bc)

    echo "Estimated costs:"
    echo "  Per hour:  \$$HOURLY_COST"
    echo "  Per day:   \$$DAILY_COST"
    echo "  Per month: \$$MONTHLY_COST (if running 24/7)"
    echo "  + ~\$7/month EBS storage"
    echo "  + ~\$0.035/hr for 6 public IPs"
    ;;

  # --------------------------------------------------------------------------
  # SSH — Quick SSH into any instance by role
  # Usage: ./lab-control.sh ssh sh    (SSH into search head)
  #        ./lab-control.sh ssh idx1  (SSH into indexer 1)
  # --------------------------------------------------------------------------
  ssh)
    ROLE=$2
    case $ROLE in
      lm-ds) NAME="splunk-lm-ds" ;;
      cm)    NAME="splunk-cm" ;;
      idx1)  NAME="splunk-idx1" ;;
      idx2)  NAME="splunk-idx2" ;;
      idx3)  NAME="splunk-idx3" ;;
      sh)    NAME="splunk-sh" ;;
      *)
        echo "Usage: $0 ssh <role>"
        echo "Roles: lm-ds, cm, idx1, idx2, idx3, sh"
        exit 1
        ;;
    esac

    IP=$(aws ec2 describe-instances \
      --region $REGION \
      --filters "Name=tag:Name,Values=$NAME" \
                 "Name=instance-state-name,Values=running" \
      --query 'Reservations[0].Instances[0].PublicIpAddress' \
      --output text)

    if [ "$IP" == "None" ] || [ -z "$IP" ]; then
      echo "Instance $NAME is not running or not found."
      exit 1
    fi

    echo "Connecting to $NAME at $IP..."
    ssh -i $KEY_PATH ec2-user@$IP
    ;;

  # --------------------------------------------------------------------------
  # HELP
  # --------------------------------------------------------------------------
  *)
    echo "Splunk PoC Lab Control"
    echo ""
    echo "Usage: $0 <command>"
    echo ""
    echo "Commands:"
    echo "  stop        Stop all instances (saves money)"
    echo "  start       Start all instances"
    echo "  status      Show instance states and IPs"
    echo "  update-ip   Update security groups with your current IP"
    echo "  costs       Show running cost estimate"
    echo "  ssh <role>  SSH into an instance (lm-ds/cm/idx1/idx2/idx3/sh)"
    echo ""
    ;;

esac
