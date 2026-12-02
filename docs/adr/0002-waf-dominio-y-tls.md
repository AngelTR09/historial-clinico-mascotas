# ADR 0002. WAF en CloudFront, dominio propio y TLS de extremo a extremo

- Estado: **propuesto**. El código está preparado y apagado (`habilitar_waf = false`, `dominio = ""`).
- Pendiente de decidir: dominio, aprobación del costo, excepción de región y alcance del PMV.

## Contexto

El diagrama final dibuja Route 53, ACM y un WAF **asociado a CloudFront** (no un salto entre Route 53 y CloudFront).
El equipo anotó el 2026-11-11 que van en el PMV, pero el documento de alcance del PMV (`ALCANCE-PMV`, fuera de este
repositorio) todavía los da por diferidos. **Hay que actualizar uno de los dos documentos antes de habilitarlos.**

## Excepción a "solo us-east-2"

CloudFront solo acepta un Web ACL de alcance `CLOUDFRONT` y un certificado de ACM creados en **us-east-1**. Es un
requisito de AWS. Solo esos dos recursos usan el proveedor `aws.us_east_1`; el certificado del ALB, y todo lo demás,
sigue en us-east-2. Los roles de despliegue pueden usar en us-east-1 únicamente ACM y WAF. Si la cuenta del
laboratorio tiene denegada esa región por una política de la organización o del usuario, el apply fallará: hay que
comprobarlo antes. **Pendiente: que el docente acepte la excepción.**

## Diseño

- **Una zona de Route 53 compartida**, creada por el bootstrap (variable `dominio`). Tres zonas con el mismo nombre no
  funcionan. Convención: prod en la raíz, `dev.<dominio>` y `qa.<dominio>`. Cada rol de despliegue solo escribe los
  registros de su entorno (el de prod puede además escribir validaciones de certificado `_….<dominio>`).
- **Dos certificados** por entorno, validados por DNS: el de la web (us-east-1) y el de `origen.<dominio>` para el ALB
  (us-east-2).
- **CloudFront** usa el dominio y el certificado, TLS mínimo `TLSv1.2_2021`, y habla con el ALB por HTTPS usando
  `origen.<dominio>`. El ALB deja de escuchar en el 80 y su grupo de seguridad abre solo el 443.
- **CORS** del bucket de evidencias: el dominio propio.
- **WAF**: reglas administradas común, reputación de IP y entradas maliciosas conocidas, y un límite de tasa para
  `/api/public/` (2000 solicitudes por IP cada 5 minutos). La regla `SizeRestrictions_BODY` solo cuenta, porque la
  carga masiva supera los 8 KB que bloquearía.

El ALB ya solo admite la lista de prefijos de CloudFront, pero eso incluye distribuciones de otras cuentas. Exigir una
cabecera secreta entre CloudFront y el ALB lo cerraría y queda fuera de este cambio.

## Costo

Aproximado y sin verificar; **confirmar en la calculadora de AWS**: el Web ACL unos USD 5 al mes y USD 1 por regla
(cuatro reglas, unos USD 9 al mes por entorno) más un cobro por volumen de solicitudes; la zona unos USD 0,50 al mes;
el dominio, su registro anual; los certificados públicos de ACM no cobran. Con tres entornos y WAF son unos
USD 27 al mes si no se destruyen.

## Cómo habilitarlo

1. Registrar el dominio (**pendiente**).
2. Bootstrap: `dominio = "<dominio>"` en `terraform.tfvars`, aplicar, y delegar el dominio en el registrador a los
   `servidores_de_nombres` de la salida. Esperar a que `dig NS <dominio>` los muestre: sin delegación, la validación
   del certificado no termina.
3. En `infra/envs/dev/variables.tf`: `dominio = "dev.<dominio>"`, `id_zona_dns` y, con el costo aprobado,
   `habilitar_waf = true`. Pull request.
4. El cambio de HTTP a HTTPS entre CloudFront y el ALB corta la API unos minutos mientras la distribución se actualiza.

## Cómo comprobarlo

- `https://dev.<dominio>/api/health` responde 200.
- Bloqueo del WAF:
  `curl -s -o /dev/null -w '%{http_code}\n' "https://dev.<dominio>/api/health?x=%24%7Bjndi%3Aldap%3A%2F%2Fexample%7D"`
  responde 403.
- `curl --max-time 5 https://<DNS del ALB>/health` no conecta.
