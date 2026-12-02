# Zona pública del dominio del proyecto, compartida por dev, qa y prod: tres zonas con el mismo nombre no
# funcionan, porque el registrador solo puede delegar en una. La crea el bootstrap y no se destruye entre sesiones:
# una zona nueva cambia sus servidores de nombres y habría que volver a delegar el dominio.
resource "aws_route53_zone" "principal" {
  #checkov:skip=CKV2_AWS_38:Sin DNSSEC: exige una clave KMS en us-east-1 y delegacion en el registrador; ningun RNF lo pide
  #checkov:skip=CKV2_AWS_39:Sin registro de consultas DNS: cobra por volumen y ningun RNF lo pide
  name    = var.dominio
  comment = "Dominio de Historial Clinico Mascotas"

  tags = var.etiquetas_comunes

  lifecycle {
    prevent_destroy = true
  }
}
