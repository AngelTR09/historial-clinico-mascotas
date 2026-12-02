# Habilitar `prod`

**Estado: BLOQUEADO.** El equipo pidió no habilitar `prod` hasta que los permisos IAM, la protección del environment
y las aprobaciones estén definidos y revisados. Las firmas de esta página son una forma propuesta de dejarlo
registrado; no vienen de la guía ni del curso y el equipo puede cambiarla.

## Qué lo impide hoy

| Barrera | Dónde |
|---|---|
| No existe el rol de AWS de prod: `entornos_despliegue` es `["dev", "qa"]` | `infra/envs/bootstrap/variables.tf` |
| El job `prod` no corre sin la variable del repositorio `PROD_HABILITADO=true` | `deploy.yml` y `desplegar-entorno.yml` |
| El despliegue se detiene si `prod` no exige revisores, admite otra rama que `main` o permite aprobar el propio despliegue | `verificar-proteccion.sh` |
| El plan no puede destruir ni desproteger recursos con datos | `revisar-plan.sh` |

Estas barreras no impiden un `terraform apply` a mano con credenciales de administrador: **no hacerlo**.

## 1. Permisos IAM a revisar

Leer `infra/modules/github-oidc/main.tf` y el plan del bootstrap con `prod` agregado.

- [ ] Servicios con comodín (`rds:*`, `s3:*`, `kms:*`…) en el rol de despliegue: cuáles se aceptan.
- [ ] El rol puede crear roles `hcm-prod-*` y escribirles políticas. ¿Hay un *permissions boundary* obligatorio?
      Preparado y **apagado** (`docs/limite-de-permisos.md`). Sin él, un workflow comprometido puede crear un rol más
      amplio que el propio: encenderlo y probarlo antes de habilitar prod, y revisar sus acciones.
- [ ] Negación de recursos etiquetados con otro `Env`, y negación de nombres ajenos para `dev`.
- [ ] Permisos en us-east-1 (ACM y WAF) y sobre Route 53, si se usa dominio.
- [ ] El rol de plan (solo lectura) no puede leer evidencias ni secretos de prod.
- [ ] Quién tiene credenciales de administrador en la cuenta y con MFA.

## 2. Protección en GitHub

- [ ] `main` protegida: pull request, aprobación, checks obligatorios, sin push directo ni excepciones de administrador.
- [ ] Environment `prod`: *Required reviewers*, *Prevent self-review*, *Deployment branches* solo `main`.
- [ ] Quién puede editar los workflows, los environments y las variables.

## 3. Aprobaciones

- [ ] Quiénes aprueban un despliegue a prod (al menos dos personas disponibles).
- [ ] Qué se comprueba en `qa` antes de aprobar.
- [ ] Respaldos y retención de prod; quién puede restaurar. Los valores actuales de Multi-AZ y tareas mínimas
      (`infra/envs/prod/variables.tf`) frente a los RNF 08 y 11.

## Firmas (propuesta)

| Revisión | Responsable | Fecha | Firma |
|---|---|---|---|
| Permisos IAM | **por definir** | | |
| Protección del environment y de `main` | **por definir** | | |
| Aprobaciones y respaldos | **por definir** | | |

## Habilitar (solo con las revisiones firmadas)

1. `entornos_despliegue = ["dev", "qa", "prod"]` en el `terraform.tfvars` del bootstrap; revisar el plan y aplicar.
2. Crear el environment `prod` con su protección, la variable `AWS_ROLE_ARN` y el secreto `CORREO_REMITENTE`.
3. Crear la variable del repositorio `PROD_HABILITADO=true`.

Para volver a bloquearlo: borrar `PROD_HABILITADO`.
