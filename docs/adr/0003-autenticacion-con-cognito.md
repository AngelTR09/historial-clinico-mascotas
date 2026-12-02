# ADR 0003. Autenticación con Cognito

- Estado: **propuesto**. La API ya verifica tokens de Cognito; está apagado (`autenticacion = "local"`).
- Pendiente: inicio de sesión de la web contra Cognito, alta de cuentas nuevas y prueba de red en dev.

## Qué hace la API con `autenticacion = "cognito"`

- Comprueba cada token de acceso: firma RS256 con las claves públicas del pool, emisor, vencimiento,
  `token_use = access`, `client_id` y el grupo del rol (`duenos` o `veterinarios`).
- Traduce el `sub` a la cuenta vinculada (`owners.cognito_sub`, `vets.cognito_sub`; migración 0014).
- Si no puede descargar las claves o consultar la base responde **503**, no 401.
- El acceso del veterinario a una mascota (RN 10) lo sigue firmando la API.
- El inicio de sesión local responde 409. La verificación del correo del alta sí activa la cuenta, pero responde
  409 en lugar de entregar una sesión.

## Vincular una cuenta

`POST /auth/cognito/vincular`, con el token de acceso en `Authorization` y `{ "rol", "tokenIdentidad" }` en el
cuerpo. Exige que el token de identidad traiga el correo verificado por Cognito y que exista una cuenta de ese rol
que **ya verificó el mismo correo** en el sistema. Una cuenta vinculada no se reasigna; deshacer un vínculo es una
operación manual en la base.

Cada usuario debe estar además en su grupo:

```bash
aws cognito-idp admin-add-user-to-group --user-pool-id <pool> --username <correo> --group-name duenos
```

## Lo que falta antes de usarlo

1. **La web.** Hoy envía correo, contraseña y código a la API. Falta que inicie sesión contra Cognito (SRP), renueve
   tokens, llame a la vinculación y cierre sesión. Además hay que decidir si se conserva el código por correo en cada
   inicio de sesión o se usa el flujo de Cognito.
2. **Cuentas nuevas.** El alta sigue creando la cuenta con la API (correo verificado con código) y después la persona
   se registra en Cognito y vincula. No hay alta en un solo paso.
3. **Asignación de grupos.** Es manual. Automatizarla (disparador de Cognito) no está hecho.
4. **Red.** Verificar un token exige descargar
   `https://cognito-idp.us-east-2.amazonaws.com/<pool>/.well-known/jwks.json`. Con la API privada sin NAT hace falta
   el endpoint `cognito-idp` (`endpoint_cognito = true`). Cognito admite PrivateLink si el pool no tiene dominio
   (<https://docs.aws.amazon.com/cognito/latest/developerguide/vpc-interface-endpoints.html>), pero **no se ha
   confirmado que el JWKS se sirva por ese endpoint**.

## Prueba en dev antes de promover

1. `autenticacion = "cognito"` en dev, con la API **pública**. Crear un usuario, ponerlo en su grupo, obtener tokens,
   vincular y llamar a `GET /api/pets`.
2. Con `api_privada = true` y `endpoint_cognito = true`, repetir. Si responde 503 y el log dice que no se pudieron
   obtener las claves, el JWKS no pasa por el endpoint: **no promover**. Alternativas, ambas por decidir: un NAT (exige
   ADR y aprobación, hoy lo prohíbe la política de costos) o entregar las claves a la tarea por configuración y
   rotarlas fuera de línea (cambio de código).

El cliente web del pool solo permite SRP y renovación de token: para pruebas por consola hace falta un cliente SRP.
