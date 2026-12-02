# Diferencias entre el diagrama y el código

Lo que hay que corregir en el diagrama (o decidir) para que coincida con el repositorio.

| Elemento del diagrama | Qué hace el código | Qué hacer en el diagrama |
|---|---|---|
| ECS hacia «secretos, parámetros y cifrado» | Los secretos llegan a la tarea desde Secrets Manager. Con `leer_parametros_ssm = true` la tarea recibe además `OCR_ENABLED` desde Parameter Store (y en red privada se crea el endpoint `ssm`). Apagado por defecto: usa la variable de entorno de Terraform. | Con la opción apagada, dibujar «parámetros» en gris; encendida, la flecha es correcta. |
| SNS | Solo alertas operativas. El correo sale por SES. | Sin cambios. |
| Cadena de OCR y carga masiva | Implementadas y apagadas por entorno (`docs/segundo-incremento.md`). | En gris en el PMV. |
| WAF, Route 53, ACM | Preparados y apagados hasta tener dominio y costo aprobado (`docs/adr/0002`). | WAF asociado a CloudFront; en gris mientras no se habiliten, si el alcance los mantiene diferidos. |
| ECS en subred privada | Preparado y apagado hasta aprobar el costo (`docs/adr/0001`). | Dibujarlo privado solo cuando se habilite. |
| API valida sesión con Cognito | Implementado en web, API y Terraform; apagado y sin probar contra un user pool real (`docs/adr/0003`). | En gris hasta encenderlo y probarlo. |
| CloudTrail y X-Ray | CloudTrail en el bootstrap; X-Ray en las Lambdas y en la API (colector). Todo apagado (`docs/adr/0004`). | En gris; si no se van a usar, quitarlos. |
