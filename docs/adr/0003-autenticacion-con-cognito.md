# ADR 0003. Autenticación con Cognito

- Estado: **propuesto**. Implementado en la API, la web y Terraform, y apagado (`autenticacion = "local"`).
- Pendiente: probarlo contra un user pool real y decidir los puntos del final. Nada se ha ejecutado contra AWS.

## Cómo funciona con `autenticacion = "cognito"`

La web se compila una sola vez; al iniciar una sesión pregunta a su API (`GET /config`) quién autentica y con qué
user pool.

| Paso | Qué ocurre |
|---|---|
| Alta | La web registra correo y contraseña en Cognito. Cognito envía el código. |
| Código | La web confirma, entra y llama a `vincular`; si no hay cuenta, a `registro` con los datos del formulario. |
| Inicio de sesión | SRP contra Cognito (la contraseña no viaja) y `vincular`. Sin cuenta, la persona completa sus datos. |
| Grupo | Al vincular o registrar, la API pone al usuario en `duenos` o `veterinarios` (`AdminAddUserToGroup`) y la web renueva el token. |
| Sesión | Token de acceso de 1 hora, renovado antes de vencer con el token de renovación (30 días). Cerrar sesión lo revoca. |
| API | Comprueba firma, emisor, vencimiento, `token_use`, `client_id` y grupo, y traduce el `sub` a la cuenta. |

Las rutas propias (`/auth/login`, `/auth/verify`, `/auth/resend-code`, `POST /owners`, `POST /vets`) responden 409.
El acceso del veterinario a una mascota (RN 10) lo sigue firmando la API. Un veterinario nuevo queda `pendiente` de
aprobación, igual que con la sesión local.

## Vincular y registrar

- `POST /auth/cognito/vincular`: exige el correo comprobado por Cognito y una cuenta **ya verificada** con ese
  correo. Sin `rol` prueba dueño y después veterinario. Una cuenta vinculada no se reasigna.
- `POST /auth/cognito/registro`: crea la cuenta con el correo del token (el del formulario se ignora) y el hash de
  una contraseña aleatoria. Reclama una cuenta creada por un veterinario (mismo documento y correo) y completa un
  alta local que quedó sin activar, anulando sus códigos pendientes.

## Cuentas que ya existen

Cada persona se registra en Cognito con **el mismo correo** y queda vinculada al confirmar. La contraseña anterior
no se migra. Una cuenta cuyo correo nunca se verificó se completa desde el alta, con el mismo documento y correo.
Antes de encender en un entorno con usuarios, avisarles.

## Límites conocidos

- **No hay "olvidé mi contraseña"** en la web (el user pool admite la recuperación por correo; la API local tampoco
  la tenía). Recomendado antes de abrirlo a usuarios reales.
- Si alguien inicia un registro en Cognito con un correo ajeno y no lo confirma, el dueño del correo verá "ya hay un
  registro". La web no reenvía el código en ese caso a propósito: confirmarlo activaría la contraseña de quien lo
  inició. Se resuelve borrando ese usuario sin confirmar (a mano) o con la recuperación de contraseña.
- MFA y contraseña temporal obligatoria no están habilitados; un usuario creado por consola con contraseña temporal
  no puede entrar.
- El grupo `albergues` no lo asigna la API.

## Red: lo que hay que comprobar

Con la API privada sin NAT hace falta el endpoint `cognito-idp` (`endpoint_cognito = true`) para dos cosas:

1. Asignar el grupo. La documentación de AWS dice que el endpoint de interfaz admite las operaciones de la API del
   user pool si el pool **no tiene dominio**
   (<https://docs.aws.amazon.com/cognito/latest/developerguide/vpc-interface-endpoints.html>).
2. Descargar `https://cognito-idp.<región>.amazonaws.com/<pool>/.well-known/jwks.json`. Esa página **no dice** que el
   JWKS se sirva por el endpoint: **sin confirmar**.

## Prueba en dev antes de promover

1. `autenticacion = "cognito"` en dev con la API **pública**. En el navegador: registrar un dueño y un veterinario,
   confirmar, entrar, esperar más de una hora (renovación) y cerrar sesión.
2. Con `api_privada = true` y `endpoint_cognito = true`, repetir. Si la API responde 503 y el log dice que no se
   pudieron obtener las claves o asignar el grupo: **no promover**. Alternativas por decidir: un NAT (exige ADR y
   aprobación; hoy lo prohíbe la política de costos) o entregar las claves a la tarea por configuración.

## Qué está probado y qué no

Probado en local: la API con tokens firmados con una clave de prueba; la web con la librería de Cognito contra
respuestas simuladas, y el paquete de producción cargado en Firefox. **No probado:** que un user pool real acepte la
firma SRP, el envío de correos de Cognito, los permisos de IAM y la red.

## Por decidir

- Si se enciende y en qué entorno primero.
- Si hace falta recuperación de contraseña antes de abrirlo.
- Si Cognito envía los correos con su remitente por defecto (tiene un límite diario bajo) o con SES.
