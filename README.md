# EFT CCY0010 — Arquitectura Web de 3 Capas (PSA)

Proyecto de la Evaluación Final Transversal de **Soluciones Cloud (CCY0010)**: diseño e implementación de un sitio web sobre una arquitectura de 3 capas en AWS Academy Learner Lab.

**Estudiante:** Pablo Esteban Soto Aranda (PSA)

## Arquitectura

- **Capa web:** Application Load Balancer (ALB) + Auto Scaling Group (ASG) de instancias EC2 en subredes públicas, en 2 zonas de disponibilidad.
- **Capa de datos:** Amazon RDS (MySQL) en modo **Multi-AZ**, desplegado en subredes privadas.
- **Almacenamiento:** Bucket Amazon S3 para recursos estáticos (imágenes).
- **Red:** VPC dedicada con subredes públicas y privadas en 2 AZs, Security Groups de mínimo privilegio (ALB ← Internet, EC2 ← ALB, RDS ← EC2).

## Estructura del repositorio

```
server.js                      # App Node.js/Express: health check, metadata de instancia EC2, conexión a RDS, imagen desde S3
package.json
user-data.sh.tpl               # Plantilla de arranque (user-data) para el Launch Template del ASG
deploy.sh                      # Script AWS CLI (CloudShell) que crea toda la infraestructura
update-launch-template.sh      # Inyecta el endpoint real de RDS y refresca el ASG
.env.example                   # Variables de entorno que usa la app en tiempo de ejecución
```

## Variables de entorno

| Variable | Descripción |
| --- | --- |
| `PORT` | Puerto HTTP (80 en producción) |
| `DB_HOST` | Endpoint del RDS Multi-AZ |
| `DB_USER` / `DB_PASS` | Credenciales de la base de datos |
| `DB_NAME` | Nombre de la base de datos |
| `S3_IMAGE_URL` | URL pública del recurso estático en S3 |

## Despliegue

Todo el despliegue se automatizó vía AWS CLI desde CloudShell (`deploy.sh`, seguido de `update-launch-template.sh` una vez que RDS está disponible). El detalle paso a paso y las evidencias están en el informe técnico (PDF/Word) entregado junto a este repositorio.
