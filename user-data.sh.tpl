#!/bin/bash
# EFT CCY0010 - Soluciones Cloud - Pablo Soto Aranda (PSA)
# Launch Template user-data: instala Node.js, descarga el código de la app desde S3
# (subido previamente por el script de despliegue) y lo deja corriendo como servicio systemd.
set -e

dnf install -y nodejs unzip || (curl -fsSL https://rpm.nodesource.com/setup_20.x | bash - && dnf install -y nodejs unzip)

mkdir -p /opt/eft-app
cd /opt/eft-app
curl -fsSL "__APP_ZIP_URL__" -o eft-app.zip
unzip -o eft-app.zip
npm install --omit=dev

cat >/etc/systemd/system/eft-app.service <<EOF
[Unit]
Description=EFT CCY0010 PSA app
After=network.target

[Service]
Environment=PORT=80
Environment=DB_HOST=__DB_HOST__
Environment=DB_USER=__DB_USER__
Environment=DB_PASS=__DB_PASS__
Environment=DB_NAME=__DB_NAME__
Environment=S3_IMAGE_URL=__S3_IMAGE_URL__
WorkingDirectory=/opt/eft-app
ExecStart=/usr/bin/node server.js
Restart=always
User=root

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable eft-app
systemctl start eft-app
