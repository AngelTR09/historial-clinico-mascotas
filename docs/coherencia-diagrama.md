# Diferencias entre el diagrama y el código

Lo que hay que corregir en el diagrama (o decidir) para que coincida con el repositorio.

| Elemento del diagrama | Qué hace el código | Qué hacer en el diagrama |
|---|---|---|
| ECS hacia «secretos, parámetros y cifrado» | Los secretos llegan a la tarea desde Secrets Manager. El parámetro `OCR_ENABLED` se crea en Parameter Store, pero la API **no lo lee**: usa la variable de entorno que le pone Terraform. | Quitar «parámetros» de esa flecha. Leerlo desde la API exigiría cambiar código y, en red privada, un endpoint `ssm`. |
| SNS | Solo alertas operativas. El correo sale por SES. | Sin cambios. |
| Cadena de OCR y carga masiva | Implementadas y apagadas por entorno (`docs/segundo-incremento.md`). | En gris en el PMV. |
| WAF, Route 53, ACM | Preparados y apagados hasta tener dominio y costo aprobado (`docs/adr/0002`). | WAF asociado a CloudFront; en gris mientras no se habiliten, si el alcance los mantiene diferidos. |
| ECS en subred privada | Preparado y apagado hasta aprobar el costo (`docs/adr/0001`). | Dibujarlo privado solo cuando se habilite. |
| API valida sesión con Cognito | Implementado en web, API y Terraform; apagado y sin probar contra un user pool real (`docs/adr/0003`). | En gris hasta encenderlo y probarlo. |
| CloudTrail y X-Ray | CloudTrail preparado en el bootstrap; X-Ray solo en las Lambdas. Ambos apagados (`docs/adr/0004`). | En gris; si no se van a usar, quitar X-Ray de ECS. |
