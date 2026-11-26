// EFT CCY0010 - Soluciones Cloud - Pablo Soto Aranda (PSA)
// App de 3 capas: capa web (EC2 tras ALB/ASG) + capa de datos (RDS MySQL Multi-AZ) + almacenamiento (S3)
'use strict';

const express = require('express');
const mysql = require('mysql2/promise');
const http = require('http');

const app = express();
const PORT = process.env.PORT || 80;

const DB_HOST = process.env.DB_HOST || '';
const DB_USER = process.env.DB_USER || 'admin';
const DB_PASS = process.env.DB_PASS || '';
const DB_NAME = process.env.DB_NAME || 'eft_psa';
const S3_IMAGE_URL = process.env.S3_IMAGE_URL || '';

let pool = null;
if (DB_HOST) {
  pool = mysql.createPool({
    host: DB_HOST,
    user: DB_USER,
    password: DB_PASS,
    database: DB_NAME,
    waitForConnections: true,
    connectionLimit: 5,
    connectTimeout: 5000,
  });
}

// Health check endpoint for the ALB target group
app.get('/health', (req, res) => res.status(200).send('ok'));

// Fetch EC2 instance metadata (IMDSv2) so the page shows WHICH instance answered —
// this is the simplest way to demonstrate the ASG is actually load-balancing.
function getInstanceMetadata() {
  return new Promise((resolve) => {
    const tokenReq = http.request(
      {
        host: '169.254.169.254',
        path: '/latest/api/token',
        method: 'PUT',
        headers: { 'X-aws-ec2-metadata-token-ttl-seconds': '21600' },
        timeout: 500,
      },
      (tokenRes) => {
        let token = '';
        tokenRes.on('data', (c) => (token += c));
        tokenRes.on('end', () => {
          if (!token) return resolve({ instanceId: 'local', az: 'n/a' });
          const get = (path) =>
            new Promise((r) => {
              const req2 = http.request(
                { host: '169.254.169.254', path, method: 'GET', headers: { 'X-aws-ec2-metadata-token': token }, timeout: 500 },
                (res2) => {
                  let body = '';
                  res2.on('data', (c) => (body += c));
                  res2.on('end', () => r(body || 'n/a'));
                }
              );
              req2.on('error', () => r('n/a'));
              req2.end();
            });
          Promise.all([get('/latest/meta-data/instance-id'), get('/latest/meta-data/placement/availability-zone')]).then(
            ([instanceId, az]) => resolve({ instanceId, az })
          );
        });
      }
    );
    tokenReq.on('error', () => resolve({ instanceId: 'local', az: 'n/a' }));
    tokenReq.end();
  });
}

app.get('/', async (req, res) => {
  const meta = await getInstanceMetadata();
  let dbStatus = 'Sin configurar';
  let visits = null;
  let dbError = null;

  if (pool) {
    try {
      await pool.query(
        `CREATE TABLE IF NOT EXISTS visits (
           id INT AUTO_INCREMENT PRIMARY KEY,
           served_by VARCHAR(64),
           az VARCHAR(32),
           created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
         )`
      );
      await pool.query('INSERT INTO visits (served_by, az) VALUES (?, ?)', [meta.instanceId, meta.az]);
      const [rows] = await pool.query('SELECT COUNT(*) AS total FROM visits');
      visits = rows[0].total;
      dbStatus = 'Conectado (RDS MySQL)';
    } catch (e) {
      dbError = e.message;
      dbStatus = 'Error de conexión';
    }
  }

  res.send(`<!doctype html>
<html lang="es">
<head>
<meta charset="utf-8">
<title>EFT CCY0010 - Arquitectura 3 Capas (PSA)</title>
<style>
  body{font-family:Arial,Helvetica,sans-serif;background:#0f172a;color:#f1f5f9;margin:0;padding:40px 20px;}
  .card{max-width:680px;margin:0 auto;background:#1e293b;border:1px solid #334155;border-radius:12px;padding:32px;}
  h1{color:#38bdf8;font-size:22px;margin-top:0;}
  .row{display:flex;justify-content:space-between;border-bottom:1px solid #334155;padding:8px 0;font-size:14px;}
  .label{color:#94a3b8;}
  .ok{color:#4ade80;font-weight:bold;}
  .err{color:#f87171;font-weight:bold;}
  img{max-width:100%;border-radius:8px;margin-top:16px;border:1px solid #334155;}
  .footer{margin-top:24px;font-size:12px;color:#64748b;text-align:center;}
</style>
</head>
<body>
  <div class="card">
    <h1>EFT &middot; CCY0010 &middot; Soluciones Cloud &middot; Arquitectura de 3 Capas (PSA)</h1>
    <div class="row"><span class="label">Servido por instancia (EC2 / ASG)</span><span>${meta.instanceId}</span></div>
    <div class="row"><span class="label">Zona de disponibilidad</span><span>${meta.az}</span></div>
    <div class="row"><span class="label">Base de datos (RDS Multi-AZ)</span><span class="${dbError ? 'err' : 'ok'}">${dbStatus}</span></div>
    <div class="row"><span class="label">Visitas registradas en RDS</span><span>${visits !== null ? visits : (dbError || 'N/D')}</span></div>
    ${S3_IMAGE_URL ? `<img src="${S3_IMAGE_URL}" alt="Recurso estático desde S3">` : ''}
    <div class="footer">Cada recarga puede ser atendida por una instancia EC2 distinta del Auto Scaling Group, detrás del Application Load Balancer.</div>
  </div>
</body>
</html>`);
});

app.listen(PORT, () => console.log(`EFT PSA app escuchando en puerto ${PORT}`));
