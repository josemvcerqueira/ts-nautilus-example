#!/bin/bash
# Copyright (c), Mysten Labs, Inc.
# SPDX-License-Identifier: Apache-2.0

# configure_enclave.sh - Launch AWS EC2 instance with Nitro Enclaves for weather example

show_help() {
    echo "configure_enclave.sh - Launch AWS EC2 instance with Nitro Enclaves"
    echo ""
    echo "This script launches an AWS EC2 instance (m5.xlarge) with Nitro Enclaves enabled."
    echo "By default, it uses the AMI ami-085ad6ae776d8f09c, which works in us-east-1."
    echo ""
    echo "Pre-requisites:"
    echo "  - AWS CLI installed and configured with proper credentials"
    echo "  - Environment variable KEY_PAIR is set (e.g., export KEY_PAIR=my-key)"
    echo "  - yq installed (brew install yq)"
    echo ""
    echo "Usage:"
    echo "  export KEY_PAIR=<your-key-pair-name>"
    echo "  ./configure_enclave.sh"
    echo ""
    echo "Optional environment variables:"
    echo "  REGION          - AWS region (default: us-east-1)"
    echo "  AMI_ID          - AMI ID (default: ami-085ad6ae776d8f09c)"
    echo "  API_ENV_VAR_NAME - Secret env var name (default: API_KEY)"
    echo ""
    echo "Options:"
    echo "  -h, --help    Show this help message"
}

if [[ "$1" == "-h" || "$1" == "--help" ]]; then
    show_help
    exit 0
fi

############################
# Configuration
############################
REGION="${REGION:-us-east-1}"
export AWS_DEFAULT_REGION="$REGION"
AMI_ID="${AMI_ID:-ami-085ad6ae776d8f09c}"
API_ENV_VAR_NAME="${API_ENV_VAR_NAME:-API_KEY}"
ALLOWLIST_PATH="src/nautilus-server/allowed_endpoints.yaml"

############################
# Cleanup
############################
rm -f user-data.sh trust-policy.json secrets-policy.json 2>/dev/null

############################
# Validate prerequisites
############################
if [ -z "$KEY_PAIR" ]; then
    echo "Error: KEY_PAIR environment variable not set."
    echo "Run: export KEY_PAIR=<your-key-name>"
    exit 1
fi

if ! command -v yq >/dev/null 2>&1; then
    echo "Error: yq is not installed."
    echo "Install with: brew install yq"
    exit 1
fi

############################
# Instance name
############################
if [ -z "$EC2_INSTANCE_NAME" ]; then
    read -p "Enter EC2 instance name: " EC2_INSTANCE_NAME
fi

if command -v shuf >/dev/null 2>&1; then
    RANDOM_SUFFIX=$(shuf -i 100000-999999 -n 1)
else
    RANDOM_SUFFIX=$(printf "%06d" $(( RANDOM % 900000 + 100000 )))
fi

FINAL_INSTANCE_NAME="${EC2_INSTANCE_NAME}-${RANDOM_SUFFIX}"
echo "Instance will be named: $FINAL_INSTANCE_NAME"

############################
# Read endpoints
############################
if [ -f "$ALLOWLIST_PATH" ]; then
    ENDPOINTS=$(yq e '.endpoints | join(" ")' $ALLOWLIST_PATH 2>/dev/null)
    if [ -n "$ENDPOINTS" ]; then
        echo "Endpoints: $ENDPOINTS"
        # Patch AWS region in endpoints if present
        ENDPOINTS=$(echo "$ENDPOINTS" \
          | sed "s|kms\.[^.]*\.amazonaws\.com|kms.$REGION.amazonaws.com|g" \
          | sed "s|secretsmanager\.[^.]*\.amazonaws\.com|secretsmanager.$REGION.amazonaws.com|g")
    fi
else
    echo "Warning: $ALLOWLIST_PATH not found"
    ENDPOINTS=""
fi

############################
# Secret configuration
############################
read -p "Do you want to use a secret (for API_KEY)? (y/n): " USE_SECRET

if [[ ! "$USE_SECRET" =~ ^[YyNn]$ ]]; then
    echo "Error: Please enter 'y' or 'n'"
    exit 1
fi

ROLE_NAME=""
if [[ "$USE_SECRET" =~ ^[Yy]$ ]]; then
    read -p "Create new secret or use existing? (new/existing): " SECRET_CHOICE

    if [[ "$SECRET_CHOICE" =~ ^[Nn]ew$ ]]; then
        read -p "Enter secret name: " USER_SECRET_NAME
        read -s -p "Enter secret value: " SECRET_VALUE
        echo ""

        echo "Creating secret '$USER_SECRET_NAME'..."
        SECRET_ARN=$(aws secretsmanager create-secret \
          --name "$USER_SECRET_NAME" \
          --secret-string "$SECRET_VALUE" \
          --region "$REGION" \
          --query 'ARN' --output text)

        if [ $? -ne 0 ] || [ -z "$SECRET_ARN" ]; then
            echo "Failed to create secret."
            exit 1
        fi
        echo "Secret created: $SECRET_ARN"

    elif [[ "$SECRET_CHOICE" =~ ^[Ee]xisting$ ]]; then
        read -p "Enter secret ARN: " SECRET_ARN

        echo "Validating secret..."
        if ! aws secretsmanager get-secret-value --secret-id "$SECRET_ARN" --region "$REGION" >/dev/null 2>&1; then
            echo "Error: Cannot access secret"
            exit 1
        fi
        echo "Secret validated"
    else
        echo "Invalid choice"
        exit 1
    fi

    # Create IAM role for secret access
    ROLE_NAME="role-${FINAL_INSTANCE_NAME}"
    echo "Creating IAM role '$ROLE_NAME'..."

    cat <<EOF > trust-policy.json
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Principal": { "Service": "ec2.amazonaws.com" },
    "Action": "sts:AssumeRole"
  }]
}
EOF

    aws iam create-role --role-name "$ROLE_NAME" \
        --assume-role-policy-document file://trust-policy.json >/dev/null 2>&1

    cat <<EOF > secrets-policy.json
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Action": ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"],
    "Resource": "$SECRET_ARN"
  }]
}
EOF

    aws iam put-role-policy --role-name "$ROLE_NAME" \
        --policy-name "$FINAL_INSTANCE_NAME" \
        --policy-document file://secrets-policy.json >/dev/null 2>&1

    aws iam create-instance-profile --instance-profile-name "$ROLE_NAME" >/dev/null 2>&1
    aws iam add-role-to-instance-profile \
        --instance-profile-name "$ROLE_NAME" \
        --role-name "$ROLE_NAME" >/dev/null 2>&1

    # Update expose_enclave.sh with secret fetching
    if [[ "$(uname)" == "Darwin" ]]; then
        sed -i '' '/SECRET_VALUE=/d' expose_enclave.sh 2>/dev/null || true
        sed -i '' '/echo.*secrets\.json/d' expose_enclave.sh 2>/dev/null || true
        sed -i '' "/# Secrets-block/a\\
SECRET_VALUE=\$(aws secretsmanager get-secret-value --secret-id ${SECRET_ARN} --region ${REGION} | jq -r .SecretString)\\
echo \"\$SECRET_VALUE\" | jq -R '{\"${API_ENV_VAR_NAME}\": .}' > secrets.json\\
" expose_enclave.sh
    else
        sed -i '/SECRET_VALUE=/d' expose_enclave.sh 2>/dev/null || true
        sed -i '/echo.*secrets\.json/d' expose_enclave.sh 2>/dev/null || true
        sed -i "/# Secrets-block/a\\
SECRET_VALUE=\$(aws secretsmanager get-secret-value --secret-id ${SECRET_ARN} --region ${REGION} | jq -r .SecretString)\\
echo \"\$SECRET_VALUE\" | jq -R '{\"${API_ENV_VAR_NAME}\": .}' > secrets.json" expose_enclave.sh
    fi
else
    echo "Configuring without secrets..."
    if [[ "$(uname)" == "Darwin" ]]; then
        sed -i '' '/SECRET_VALUE=/d' expose_enclave.sh 2>/dev/null || true
        sed -i '' '/echo.*secrets\.json/d' expose_enclave.sh 2>/dev/null || true
        sed -i '' "/# Secrets-block/a\\
echo '{}' > secrets.json\\
" expose_enclave.sh
    else
        sed -i '/SECRET_VALUE=/d' expose_enclave.sh 2>/dev/null || true
        sed -i '/echo.*secrets\.json/d' expose_enclave.sh 2>/dev/null || true
        sed -i "/# Secrets-block/a\\
echo '{}' > secrets.json" expose_enclave.sh
    fi
fi

############################
# Create user-data script
############################
cat <<'EOF' > user-data.sh
#!/bin/bash
sudo yum update -y
sudo yum install -y aws-nitro-enclaves-cli-devel aws-nitro-enclaves-cli docker nano socat git make

sudo usermod -aG docker ec2-user

sudo systemctl start nitro-enclaves-allocator.service && sudo systemctl enable nitro-enclaves-allocator.service
sudo systemctl start docker && sudo systemctl enable docker
sudo systemctl enable nitro-enclaves-vsock-proxy.service
EOF

# Add endpoints to vsock-proxy config
if [ -n "$ENDPOINTS" ]; then
    for ep in $ENDPOINTS; do
        echo "echo \"- {address: $ep, port: 443}\" | sudo tee -a /etc/nitro_enclaves/vsock-proxy.yaml" >> user-data.sh
    done
fi

cat <<'EOF' >> user-data.sh
sudo systemctl stop nitro-enclaves-allocator.service

ALLOCATOR_YAML=/etc/nitro_enclaves/allocator.yaml
sudo sed -r "s/^(\s*memory_mib\s*:\s*).*/\13072/" -i "${ALLOCATOR_YAML}"

sudo systemctl start nitro-enclaves-allocator.service && sudo systemctl enable nitro-enclaves-allocator.service
EOF

# Add vsock-proxy commands for endpoints
if [ -n "$ENDPOINTS" ]; then
    PORT=8101
    for ep in $ENDPOINTS; do
        echo "vsock-proxy $PORT $ep 443 --config /etc/nitro_enclaves/vsock-proxy.yaml &" >> user-data.sh
        PORT=$((PORT+1))
    done
fi

############################
# Update run.sh with endpoints
############################
ip=64
endpoints_config=""
for ep in $ENDPOINTS; do
    endpoints_config="${endpoints_config}echo \"127.0.0.${ip}   ${ep}\" >> /etc/hosts"$'\n'
    ip=$((ip+1))
done

if [[ "$(uname)" == "Darwin" ]]; then
    sed -i '' '/echo "127.0.0.[0-9]*   .*" >> \/etc\/hosts/d' src/nautilus-server/run.sh
else
    sed -i '/echo "127.0.0.[0-9]*   .*" >> \/etc\/hosts/d' src/nautilus-server/run.sh
fi

tmp_hosts="/tmp/endpoints_config.txt"
echo "$endpoints_config" > "$tmp_hosts"

if [[ "$(uname)" == "Darwin" ]]; then
    sed -i '' "/echo \"127.0.0.1   localhost\" > \/etc\/hosts/ r $tmp_hosts" src/nautilus-server/run.sh
else
    sed -i "/echo \"127.0.0.1   localhost\" > \/etc\/hosts/ r $tmp_hosts" src/nautilus-server/run.sh
fi
rm "$tmp_hosts"

# Add traffic forwarders
ip_forwarder=64
port_forwarder=8101
traffic_config=""
for ep in $ENDPOINTS; do
    traffic_config="${traffic_config}python3 /traffic_forwarder.py 127.0.0.${ip_forwarder} 443 3 ${port_forwarder} &"$'\n'
    ip_forwarder=$((ip_forwarder+1))
    port_forwarder=$((port_forwarder+1))
done

if [[ "$(uname)" == "Darwin" ]]; then
    sed -i '' '/python3 \/traffic_forwarder.py/d' src/nautilus-server/run.sh
else
    sed -i '/python3 \/traffic_forwarder.py/d' src/nautilus-server/run.sh
fi

tmp_traffic="/tmp/traffic_config.txt"
echo "$traffic_config" > "$tmp_traffic"

if [[ "$(uname)" == "Darwin" ]]; then
    sed -i '' "/# Traffic-forwarder-block/ r $tmp_traffic" src/nautilus-server/run.sh
else
    sed -i "/# Traffic-forwarder-block/ r $tmp_traffic" src/nautilus-server/run.sh
fi
rm "$tmp_traffic"

echo "Updated run.sh"

############################
# Security Group
############################
SECURITY_GROUP_NAME="nautilus-enclave-sg"

SECURITY_GROUP_ID=$(aws ec2 describe-security-groups \
  --region "$REGION" \
  --group-names "$SECURITY_GROUP_NAME" \
  --query "SecurityGroups[0].GroupId" \
  --output text 2>/dev/null)

if [ "$SECURITY_GROUP_ID" = "None" ] || [ -z "$SECURITY_GROUP_ID" ]; then
    echo "Creating security group..."
    SECURITY_GROUP_ID=$(aws ec2 create-security-group \
      --region "$REGION" \
      --group-name "$SECURITY_GROUP_NAME" \
      --description "Nautilus enclave security group" \
      --query "GroupId" --output text)

    aws ec2 authorize-security-group-ingress --region "$REGION" \
      --group-id "$SECURITY_GROUP_ID" --protocol tcp --port 22 --cidr 0.0.0.0/0
    aws ec2 authorize-security-group-ingress --region "$REGION" \
      --group-id "$SECURITY_GROUP_ID" --protocol tcp --port 443 --cidr 0.0.0.0/0
    aws ec2 authorize-security-group-ingress --region "$REGION" \
      --group-id "$SECURITY_GROUP_ID" --protocol tcp --port 3000 --cidr 0.0.0.0/0
else
    echo "Using existing security group: $SECURITY_GROUP_ID"
fi

############################
# Launch EC2
############################
echo "Launching EC2 instance..."

INSTANCE_ID=$(aws ec2 run-instances \
  --region "$REGION" \
  --image-id "$AMI_ID" \
  --instance-type m5.xlarge \
  --key-name "$KEY_PAIR" \
  --user-data file://user-data.sh \
  --block-device-mappings '[{"DeviceName":"/dev/xvda","Ebs":{"VolumeSize":200}}]' \
  --enclave-options Enabled=true \
  --security-group-ids "$SECURITY_GROUP_ID" \
  --tag-specifications "ResourceType=instance,Tags=[{Key=Name,Value=${FINAL_INSTANCE_NAME}}]" \
  --query "Instances[0].InstanceId" --output text)

echo "Instance ID: $INSTANCE_ID"
echo "Waiting for instance to start..."
aws ec2 wait instance-running --instance-ids "$INSTANCE_ID" --region "$REGION"

if [ -n "$ROLE_NAME" ]; then
    echo "Attaching IAM role..."
    aws ec2 associate-iam-instance-profile \
        --instance-id "$INSTANCE_ID" \
        --iam-instance-profile Name="$ROLE_NAME" \
        --region "$REGION" >/dev/null 2>&1
fi

sleep 5

# Update expose_enclave.sh with role name
if [[ "$(uname)" == "Darwin" ]]; then
    sed -i '' "s/^ROLE_NAME=\".*\"/ROLE_NAME=\"$ROLE_NAME\"/" expose_enclave.sh
else
    sed -i "s/^ROLE_NAME=\".*\"/ROLE_NAME=\"$ROLE_NAME\"/" expose_enclave.sh
fi

PUBLIC_IP=$(aws ec2 describe-instances \
  --instance-ids "$INSTANCE_ID" \
  --region "$REGION" \
  --query "Reservations[].Instances[].PublicIpAddress" \
  --output text)

echo ""
echo "=========================================="
echo "EC2 Instance launched successfully!"
echo "=========================================="
echo ""
echo "Instance: $FINAL_INSTANCE_NAME"
echo "Public IP: $PUBLIC_IP"
echo ""
echo "Next steps:"
echo "1. Wait 2-3 minutes for instance initialization"
echo "2. SSH: ssh -i ~/.ssh/${KEY_PAIR}.pem ec2-user@${PUBLIC_IP}"
echo "3. Clone repo and run: make && make run"
echo "4. Run expose_enclave.sh to expose the enclave"
