#!/bin/bash
# EFT CCY0010 - Soluciones Cloud - Pablo Soto Aranda (PSA)
# Despliega VPC (2 AZs, subredes públicas/privadas) + ALB/ASG + RDS Multi-AZ + S3
# Ejecutar en AWS CloudShell (us-east-1), dentro del AWS Academy Learner Lab.
set -euo pipefail

# ---------------- Config ----------------
REGION="us-east-1"
SUFFIX="psa"                       # iniciales del estudiante (Pablo Soto Aranda)
AZ1="us-east-1a"
AZ2="us-east-1b"
VPC_CIDR="10.0.0.0/16"
PUB1_CIDR="10.0.0.0/24"
PUB2_CIDR="10.0.1.0/24"
PRIV1_CIDR="10.0.10.0/24"
PRIV2_CIDR="10.0.11.0/24"
DB_NAME="eft_${SUFFIX}"
DB_USER="admin"
DB_PASS="$(openssl rand -base64 16 | tr -dc 'A-Za-z0-9' | head -c 20)"
INSTANCE_TYPE="t3.micro"
ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
BUCKET="static-${SUFFIX}-eft-${ACCOUNT_ID}"

OUT="$(dirname "$0")/resources.env"
echo "# Recursos EFT-PSA — generado $(date -u)" > "$OUT"

log() { echo -e "\n>>> $1"; }
save() { echo "$1=\"$2\"" >> "$OUT"; }

# ---------------- VPC ----------------
log "Creando VPC"
VPC_ID=$(aws ec2 create-vpc --cidr-block "$VPC_CIDR" --region "$REGION" \
  --tag-specifications "ResourceType=vpc,Tags=[{Key=Name,Value=vpc-${SUFFIX}-eft}]" \
  --query 'Vpc.VpcId' --output text)
aws ec2 modify-vpc-attribute --vpc-id "$VPC_ID" --enable-dns-hostnames '{"Value":true}'
save VPC_ID "$VPC_ID"

log "Creando Internet Gateway"
IGW_ID=$(aws ec2 create-internet-gateway \
  --tag-specifications "ResourceType=internet-gateway,Tags=[{Key=Name,Value=igw-${SUFFIX}-eft}]" \
  --query 'InternetGateway.InternetGatewayId' --output text)
aws ec2 attach-internet-gateway --internet-gateway-id "$IGW_ID" --vpc-id "$VPC_ID"
save IGW_ID "$IGW_ID"

log "Creando subredes (2 públicas + 2 privadas)"
PUB_SUB1=$(aws ec2 create-subnet --vpc-id "$VPC_ID" --cidr-block "$PUB1_CIDR" --availability-zone "$AZ1" \
  --tag-specifications "ResourceType=subnet,Tags=[{Key=Name,Value=subnet-publica-${SUFFIX}-1}]" \
  --query 'Subnet.SubnetId' --output text)
PUB_SUB2=$(aws ec2 create-subnet --vpc-id "$VPC_ID" --cidr-block "$PUB2_CIDR" --availability-zone "$AZ2" \
  --tag-specifications "ResourceType=subnet,Tags=[{Key=Name,Value=subnet-publica-${SUFFIX}-2}]" \
  --query 'Subnet.SubnetId' --output text)
PRIV_SUB1=$(aws ec2 create-subnet --vpc-id "$VPC_ID" --cidr-block "$PRIV1_CIDR" --availability-zone "$AZ1" \
  --tag-specifications "ResourceType=subnet,Tags=[{Key=Name,Value=subnet-privada-${SUFFIX}-1}]" \
  --query 'Subnet.SubnetId' --output text)
PRIV_SUB2=$(aws ec2 create-subnet --vpc-id "$VPC_ID" --cidr-block "$PRIV2_CIDR" --availability-zone "$AZ2" \
  --tag-specifications "ResourceType=subnet,Tags=[{Key=Name,Value=subnet-privada-${SUFFIX}-2}]" \
  --query 'Subnet.SubnetId' --output text)
for s in $PUB_SUB1 $PUB_SUB2; do aws ec2 modify-subnet-attribute --subnet-id "$s" --map-public-ip-on-launch; done
save PUB_SUB1 "$PUB_SUB1"; save PUB_SUB2 "$PUB_SUB2"; save PRIV_SUB1 "$PRIV_SUB1"; save PRIV_SUB2 "$PRIV_SUB2"

log "Tablas de ruteo"
PUB_RT=$(aws ec2 create-route-table --vpc-id "$VPC_ID" \
  --tag-specifications "ResourceType=route-table,Tags=[{Key=Name,Value=rt-publica-${SUFFIX}}]" \
  --query 'RouteTable.RouteTableId' --output text)
aws ec2 create-route --route-table-id "$PUB_RT" --destination-cidr-block 0.0.0.0/0 --gateway-id "$IGW_ID" >/dev/null
aws ec2 associate-route-table --route-table-id "$PUB_RT" --subnet-id "$PUB_SUB1" >/dev/null
aws ec2 associate-route-table --route-table-id "$PUB_RT" --subnet-id "$PUB_SUB2" >/dev/null

PRIV_RT=$(aws ec2 create-route-table --vpc-id "$VPC_ID" \
  --tag-specifications "ResourceType=route-table,Tags=[{Key=Name,Value=rt-privada-${SUFFIX}}]" \
  --query 'RouteTable.RouteTableId' --output text)
aws ec2 associate-route-table --route-table-id "$PRIV_RT" --subnet-id "$PRIV_SUB1" >/dev/null
aws ec2 associate-route-table --route-table-id "$PRIV_RT" --subnet-id "$PRIV_SUB2" >/dev/null
save PUB_RT "$PUB_RT"; save PRIV_RT "$PRIV_RT"

# ---------------- Security Groups ----------------
log "Creando Security Groups (mínimo privilegio)"
SG_ALB=$(aws ec2 create-security-group --group-name "${SUFFIX}-alb-sg" --description "ALB PSA - 80/443 desde Internet" \
  --vpc-id "$VPC_ID" --query 'GroupId' --output text)
aws ec2 create-tags --resources "$SG_ALB" --tags Key=Name,Value=${SUFFIX}-alb-sg
aws ec2 authorize-security-group-ingress --group-id "$SG_ALB" --protocol tcp --port 80 --cidr 0.0.0.0/0 >/dev/null

SG_EC2=$(aws ec2 create-security-group --group-name "${SUFFIX}-ec2-sg" --description "EC2 PSA - solo desde ALB" \
  --vpc-id "$VPC_ID" --query 'GroupId' --output text)
aws ec2 create-tags --resources "$SG_EC2" --tags Key=Name,Value=${SUFFIX}-ec2-sg
aws ec2 authorize-security-group-ingress --group-id "$SG_EC2" --protocol tcp --port 80 --source-group "$SG_ALB" >/dev/null

SG_RDS=$(aws ec2 create-security-group --group-name "${SUFFIX}-rds-sg" --description "RDS PSA - solo desde EC2" \
  --vpc-id "$VPC_ID" --query 'GroupId' --output text)
aws ec2 create-tags --resources "$SG_RDS" --tags Key=Name,Value=${SUFFIX}-rds-sg
aws ec2 authorize-security-group-ingress --group-id "$SG_RDS" --protocol tcp --port 3306 --source-group "$SG_EC2" >/dev/null
save SG_ALB "$SG_ALB"; save SG_EC2 "$SG_EC2"; save SG_RDS "$SG_RDS"

# ---------------- S3 (recursos estáticos) ----------------
log "Creando bucket S3: $BUCKET"
aws s3 mb "s3://${BUCKET}" --region "$REGION"
aws s3api put-public-access-block --bucket "$BUCKET" --public-access-block-configuration \
  BlockPublicAcls=false,IgnorePublicAcls=false,BlockPublicPolicy=false,RestrictPublicBuckets=false
cat > /tmp/bucket-policy.json <<EOF
{
  "Version": "2012-10-17",
  "Statement": [{
    "Sid": "PublicReadGetObject",
    "Effect": "Allow",
    "Principal": "*",
    "Action": "s3:GetObject",
    "Resource": "arn:aws:s3:::${BUCKET}/*"
  }]
}
EOF
aws s3api put-bucket-policy --bucket "$BUCKET" --policy file:///tmp/bucket-policy.json
aws s3api put-bucket-tagging --bucket "$BUCKET" --tagging "TagSet=[{Key=Name,Value=s3-${SUFFIX}-eft}]"
save BUCKET "$BUCKET"

echo ">>> Generando imagen de referencia estática"
python3 - "$BUCKET" <<'PYEOF'
import sys
from PIL import Image, ImageDraw
img = Image.new('RGB', (480,240), '#0f172a')
d = ImageDraw.Draw(img)
d.rectangle([10,10,470,230], outline='#38bdf8', width=3)
d.text((30,40), 'EFT CCY0010', fill='#38bdf8')
d.text((30,80), 'Arquitectura 3 Capas', fill='#f1f5f9')
d.text((30,110), 'ALB + ASG + RDS Multi-AZ + S3', fill='#94a3b8')
d.text((30,150), 'Pablo Soto Aranda (PSA)', fill='#38bdf8')
img.save('/tmp/static-ref.png')
PYEOF
aws s3 cp /tmp/static-ref.png "s3://${BUCKET}/static/ref.png" --content-type image/png
S3_IMAGE_URL="https://${BUCKET}.s3.${REGION}.amazonaws.com/static/ref.png"
save S3_IMAGE_URL "$S3_IMAGE_URL"

# ---------------- App zip -> S3 ----------------
log "Empaquetando app y subiendo a S3"
APP_DIR="$(cd "$(dirname "$0")" && pwd)"
( cd "$APP_DIR" && zip -r -X /tmp/eft-app.zip server.js package.json >/dev/null )
aws s3 cp /tmp/eft-app.zip "s3://${BUCKET}/app/eft-app.zip"
APP_ZIP_URL="https://${BUCKET}.s3.${REGION}.amazonaws.com/app/eft-app.zip"
save APP_ZIP_URL "$APP_ZIP_URL"

# ---------------- RDS Multi-AZ ----------------
log "Creando DB Subnet Group y RDS Multi-AZ (esto tarda varios minutos)"
aws rds create-db-subnet-group --db-subnet-group-name "dbsubnet-${SUFFIX}-eft" \
  --db-subnet-group-description "DB Subnet Group PSA EFT" \
  --subnet-ids "$PRIV_SUB1" "$PRIV_SUB2" \
  --tags "Key=Name,Value=dbsubnet-${SUFFIX}-eft" >/dev/null

aws rds create-db-instance \
  --db-instance-identifier "db-${SUFFIX}-eft" \
  --db-name "$DB_NAME" \
  --engine mysql \
  --db-instance-class db.t3.micro \
  --allocated-storage 20 \
  --master-username "$DB_USER" \
  --master-user-password "$DB_PASS" \
  --db-subnet-group-name "dbsubnet-${SUFFIX}-eft" \
  --vpc-security-group-ids "$SG_RDS" \
  --multi-az \
  --no-publicly-accessible \
  --backup-retention-period 1 \
  --tags "Key=Name,Value=db-${SUFFIX}-eft" >/dev/null
save DB_NAME "$DB_NAME"; save DB_USER "$DB_USER"; save DB_PASS "$DB_PASS"

# ---------------- Launch Template ----------------
log "Resolviendo AMI Amazon Linux 2023 más reciente"
AMI_ID=$(aws ssm get-parameter --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 \
  --query 'Parameter.Value' --output text)
save AMI_ID "$AMI_ID"

log "Generando user-data"
sed -e "s|__APP_ZIP_URL__|${APP_ZIP_URL}|g" \
    -e "s|__DB_HOST__|PENDING|g" \
    -e "s|__DB_USER__|${DB_USER}|g" \
    -e "s|__DB_PASS__|${DB_PASS}|g" \
    -e "s|__DB_NAME__|${DB_NAME}|g" \
    -e "s|__S3_IMAGE_URL__|${S3_IMAGE_URL}|g" \
    "$APP_DIR/user-data.sh.tpl" > /tmp/user-data.sh
# DB_HOST se completa más abajo una vez que RDS entregue el endpoint (ver update-launch-template.sh)

USERDATA_B64=$(base64 -w0 /tmp/user-data.sh)

LT_ID=$(aws ec2 create-launch-template \
  --launch-template-name "lt-${SUFFIX}-eft" \
  --launch-template-data "{
    \"ImageId\":\"${AMI_ID}\",
    \"InstanceType\":\"${INSTANCE_TYPE}\",
    \"SecurityGroupIds\":[\"${SG_EC2}\"],
    \"UserData\":\"${USERDATA_B64}\",
    \"TagSpecifications\":[{\"ResourceType\":\"instance\",\"Tags\":[{\"Key\":\"Name\",\"Value\":\"ec2-${SUFFIX}-eft\"}]}]
  }" \
  --query 'LaunchTemplate.LaunchTemplateId' --output text)
save LT_ID "$LT_ID"

# ---------------- ALB + Target Group ----------------
log "Creando Target Group y ALB"
TG_ARN=$(aws elbv2 create-target-group --name "tg-${SUFFIX}-eft" --protocol HTTP --port 80 \
  --vpc-id "$VPC_ID" --target-type instance \
  --health-check-path /health --health-check-interval-seconds 15 --healthy-threshold-count 2 \
  --query 'TargetGroups[0].TargetGroupArn' --output text)
save TG_ARN "$TG_ARN"

ALB_ARN=$(aws elbv2 create-load-balancer --name "alb-${SUFFIX}-eft" \
  --subnets "$PUB_SUB1" "$PUB_SUB2" --security-groups "$SG_ALB" --scheme internet-facing --type application \
  --tags "Key=Name,Value=alb-${SUFFIX}-eft" \
  --query 'LoadBalancers[0].LoadBalancerArn' --output text)
save ALB_ARN "$ALB_ARN"

aws elbv2 create-listener --load-balancer-arn "$ALB_ARN" --protocol HTTP --port 80 \
  --default-actions "Type=forward,TargetGroupArn=${TG_ARN}" >/dev/null

ALB_DNS=$(aws elbv2 describe-load-balancers --load-balancer-arns "$ALB_ARN" --query 'LoadBalancers[0].DNSName' --output text)
save ALB_DNS "$ALB_DNS"

# ---------------- Auto Scaling Group ----------------
log "Creando Auto Scaling Group"
aws autoscaling create-auto-scaling-group \
  --auto-scaling-group-name "asg-${SUFFIX}-eft" \
  --launch-template "LaunchTemplateId=${LT_ID},Version=\$Latest" \
  --min-size 2 --max-size 4 --desired-capacity 2 \
  --target-group-arns "$TG_ARN" \
  --vpc-zone-identifier "${PUB_SUB1},${PUB_SUB2}" \
  --health-check-type ELB --health-check-grace-period 90 \
  --tags "Key=Name,Value=asg-${SUFFIX}-eft,PropagateAtLaunch=true,ResourceId=asg-${SUFFIX}-eft,ResourceType=auto-scaling-group" >/dev/null

echo ""
echo "===================================================================="
echo "Recursos base creados. Guardados en: $OUT"
echo "RDS Multi-AZ tardará ~10-15 min en quedar 'available'."
echo "Cuando esté disponible, correr ./update-launch-template.sh para"
echo "inyectar el endpoint real de RDS en el user-data y refrescar el ASG."
echo "ALB DNS (sitio web): http://${ALB_DNS}"
echo "===================================================================="
