mock_provider "aws" {}

mock_provider "aws" {
  alias = "us_east_1"
}

run "alcance_cloudfront_con_pocas_reglas" {
  command = plan

  assert {
    condition     = aws_wafv2_web_acl.borde.scope == "CLOUDFRONT" && length(aws_wafv2_web_acl.borde.rule) == 4
    error_message = "El Web ACL es de CloudFront y tiene cuatro reglas: tres administradas y el límite de tasa."
  }

  assert {
    condition     = toset(flatten([for r in aws_wafv2_web_acl.borde.rule : [for s in r.statement : [for g in s.managed_rule_group_statement : g.name]]])) == toset(["AWSManagedRulesCommonRuleSet", "AWSManagedRulesAmazonIpReputationList", "AWSManagedRulesKnownBadInputsRuleSet"])
    error_message = "Reglas administradas: conjunto común, reputación de IP y entradas maliciosas conocidas."
  }
}

run "limite_de_tasa_solo_en_la_ficha_publica" {
  command = plan

  assert {
    condition = anytrue([
      for r in aws_wafv2_web_acl.borde.rule :
      r.name == "limite-ficha-publica" && length(r.action[0].block) == 1 && r.statement[0].rate_based_statement[0].scope_down_statement[0].byte_match_statement[0].search_string == "/api/public/"
    ])
    error_message = "El límite de tasa bloquea y se aplica a /api/public/."
  }
}

run "el_tamano_del_cuerpo_solo_se_cuenta" {
  command = plan

  assert {
    condition = anytrue([
      for r in aws_wafv2_web_acl.borde.rule :
      r.name == "comunes" && r.statement[0].managed_rule_group_statement[0].rule_action_override[0].name == "SizeRestrictions_BODY" && length(r.statement[0].managed_rule_group_statement[0].rule_action_override[0].action_to_use[0].count) == 1
    ])
    error_message = "SizeRestrictions_BODY no debe bloquear la carga masiva."
  }
}

run "rechaza_un_limite_demasiado_bajo" {
  command = plan

  variables {
    limite_ficha_publica = 10
  }

  expect_failures = [var.limite_ficha_publica]
}
