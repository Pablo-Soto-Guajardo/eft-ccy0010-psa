#!/bin/bash
# EFT CCY0010 - PSA
# Espera a que RDS Multi-AZ quede disponible, inyecta su endpoint real en el user-data,
# publica una nueva versión del Launch Template y refresca las instancias del ASG.
set -euo pipefail
cd "$(dirname "$0")"
source ./resources.env

SUFFIX="psa"
REGION="us-east-1"

echo ">>> Esperando a que db-${SUFFIX}-eft quede 'available' (puede tardar 10-15 min)..."
aws rds wait db-instance-available --db-instance-identifier "db-${SUFFIX}-eft"

DB_HOST=$(aws rds describe-db-instances --db-instance-identifier "db-${SUFFIX}-eft" \
  --query 'DBInstances[0].Endpoint.Address' --output text)
echo "DB_HOST=\"$DB_HOST\"" >> resources.env
echo ">>> Endpoint RDS: $DB_HOST"

sed -e "s|__APP_ZIP_URL__|${APP_ZIP_URL}|g" \
    -e "s|__DB_HOST__|${DB_HOST}|g" \
    -e "s|__DB_USER__|${DB_USER}|g" \
    -e "s|__DB_PASS__|${DB_PASS}|g" \
    -e "s|__DB_NAME__|${DB_NAME}|g" \
    -e "s|__S3_IMAGE_URL__|${S3_IMAGE_URL}|g" \
    "./user-data.sh.tpl" > /tmp/user-data.sh
USERDATA_B64=$(base64 -w0 /tmp/user-data.sh)

echo ">>> Publicando nueva versión del Launch Template"
aws ec2 create-launch-template-version --launch-template-id "$LT_ID" \
  --source-version 1 \
  --launch-template-data "{\"UserData\":\"${USERDATA_B64}\"}" >/dev/null
aws ec2 modify-launch-template --launch-template-id "$LT_ID" --default-version '$Latest' >/dev/null

echo ">>> Iniciando Instance Refresh del ASG (relanza las instancias con el endpoint real de RDS)"
aws autoscaling start-instance-refresh --auto-scaling-group-name "asg-${SUFFIX}-eft" \
  --preferences '{"MinHealthyPercentage":50,"InstanceWarmup":90}' >/dev/null

echo ">>> Listo. Verifica en unos minutos: http://${ALB_DNS}"
