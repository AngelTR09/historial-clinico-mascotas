mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
}

variables {
  repositorio_github = "AngelTR09/historial-clinico-mascotas"
  arn_bucket_estado  = "arn:aws:s3:::hcm-tfstate-123456789012-us-east-2"
  arn_clave_estado   = "arn:aws:kms:us-east-2:123456789012:key/11111111-2222-3333-4444-555555555555"
}

run "plan_solo_para_pull_requests" {
  command = plan

  assert {
    condition     = strcontains(aws_iam_role.plan.assume_role_policy, "repo:AngelTR09/historial-clinico-mascotas:pull_request") && !strcontains(aws_iam_role.plan.assume_role_policy, "environment")
    error_message = "El rol de plan debe confiar solo en los pull_request del repositorio."
  }

  assert {
    condition     = aws_iam_role_policy_attachment.plan_lectura.policy_arn == "arn:aws:iam::aws:policy/ReadOnlyAccess"
    error_message = "El rol de plan debe ser de solo lectura."
  }
}

run "el_despliegue_solo_lo_asume_el_environment_dev" {
  command = plan

  assert {
    condition     = strcontains(aws_iam_role.despliegue["dev"].assume_role_policy, "repo:AngelTR09/historial-clinico-mascotas:environment:dev")
    error_message = "El rol de despliegue debe confiar en el environment dev del repositorio."
  }

  assert {
    condition     = !strcontains(aws_iam_role.despliegue["dev"].assume_role_policy, "ref:refs/heads") && !strcontains(aws_iam_role.despliegue["dev"].assume_role_policy, "pull_request")
    error_message = "No se mezcla el formato de rama ni el de pull_request con el environment: dejaría entrar a otros jobs."
  }

  assert {
    condition     = !strcontains(aws_iam_role.despliegue["dev"].assume_role_policy, "*")
    error_message = "La confianza del rol de despliegue no debe usar comodines."
  }

  assert {
    condition     = jsondecode(aws_iam_role.despliegue["dev"].assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == "repo:AngelTR09/historial-clinico-mascotas:environment:dev"
    error_message = "El sub debe ser exactamente uno: el del environment dev."
  }
}

run "el_despliegue_no_usa_administratoraccess" {
  command = plan

  assert {
    condition     = aws_iam_role_policy_attachment.despliegue["dev"].role == "lab09-github-actions-dev" && !strcontains(aws_iam_policy.despliegue["dev"].policy, "AdministratorAccess")
    error_message = "El rol de despliegue usa una política administrada propia, no AdministratorAccess."
  }

  assert {
    condition     = alltrue([for st in jsondecode(aws_iam_policy.despliegue["dev"].policy).Statement : !(st.Effect == "Allow" && (st.Action == "*" || try(contains(st.Action, "*"), false)))])
    error_message = "Ninguna sentencia puede conceder todas las acciones."
  }

  assert {
    condition     = length(aws_iam_policy.despliegue["dev"].policy) < 6144
    error_message = "Una política administrada de IAM no puede pasar de 6144 caracteres."
  }
}

run "el_estado_solo_se_toca_bajo_su_prefijo" {
  command = plan

  assert {
    condition = anytrue([
      for st in jsondecode(aws_iam_policy.despliegue["dev"].policy).Statement :
      st.Sid == "ListarEstadoDelPrefijo" && contains(st.Condition.StringLike["s3:prefix"], "lab09/dev") && contains(st.Condition.StringLike["s3:prefix"], "lab09/dev/*")
    ])
    error_message = "s3:ListBucket debe limitarse al prefijo del estado (lab09/dev/)."
  }

  assert {
    condition = anytrue([
      for st in jsondecode(aws_iam_policy.despliegue["dev"].policy).Statement :
      st.Sid == "LeerYEscribirElEstado" && st.Resource == "arn:aws:s3:::hcm-tfstate-123456789012-us-east-2/lab09/dev/terraform.tfstate"
      ]) && anytrue([
      for st in jsondecode(aws_iam_policy.despliegue["dev"].policy).Statement :
      st.Sid == "CrearYBorrarElArchivoDeBloqueo" && st.Resource == "arn:aws:s3:::hcm-tfstate-123456789012-us-east-2/lab09/dev/terraform.tfstate.tflock" && contains(st.Action, "s3:DeleteObject")
    ])
    error_message = "El estado y su archivo de bloqueo son los únicos objetos del bucket de estado que se escriben, y el bloqueo se puede crear y borrar."
  }

  assert {
    condition = alltrue([
      for st in jsondecode(aws_iam_policy.despliegue["dev"].policy).Statement :
      !(st.Effect == "Allow" && try(contains(tolist(st.Resource), "arn:aws:s3:::hcm-tfstate-123456789012-us-east-2/*"), false))
    ])
    error_message = "Ninguna sentencia puede dar acceso a todo el bucket de estado."
  }
}

run "passrole_solo_a_roles_del_proyecto_y_a_ecs_lambda_y_backup" {
  command = plan

  assert {
    condition = anytrue([
      for st in jsondecode(aws_iam_policy.despliegue["dev"].policy).Statement :
      try(st.Action == "iam:PassRole", false) && endswith(st.Resource, ":role/hcm-*") && contains(st.Condition.StringEquals["iam:PassedToService"], "lambda.amazonaws.com") && !contains(st.Condition.StringEquals["iam:PassedToService"], "ec2.amazonaws.com")
    ])
    error_message = "iam:PassRole se limita a los roles del proyecto y a los servicios que los usan."
  }

  assert {
    condition = anytrue([
      for st in jsondecode(aws_iam_policy.despliegue["dev"].policy).Statement :
      st.Sid == "AdjuntarSoloPoliticasPermitidas" && length(st.Condition.ArnEquals["iam:PolicyARN"]) == 5
    ])
    error_message = "Solo se pueden adjuntar a los roles del proyecto las cinco políticas administradas de la lista."
  }
}

run "el_despliegue_puede_leer_las_etiquetas_de_sus_roles" {
  command = plan

  assert {
    condition = anytrue([
      for st in jsondecode(aws_iam_policy.despliegue["dev"].policy).Statement :
      st.Sid == "RolesDelProyecto" && contains(st.Action, "iam:ListRoleTags") && contains(st.Action, "iam:TagRole")
    ])
    error_message = "El proveedor de Terraform lee las etiquetas de cada rol: sin iam:ListRoleTags el apply falla al refrescar."
  }
}

run "los_servicios_regionales_solo_en_la_region_del_laboratorio" {
  command = plan

  assert {
    condition = anytrue([
      for st in jsondecode(aws_iam_policy.despliegue["dev"].policy).Statement :
      st.Sid == "ServiciosRegionalesDelStack" && st.Condition.StringEquals["aws:RequestedRegion"] == "us-east-2"
    ])
    error_message = "Los servicios regionales solo se permiten en us-east-2."
  }
}

run "el_plan_solo_escribe_archivos_de_bloqueo_y_lee_la_configuracion" {
  command = plan

  assert {
    condition = anytrue([
      for st in jsondecode(aws_iam_role_policy.plan_estado.policy).Statement :
      st.Effect == "Allow" && contains(try(tolist(st.Action), [st.Action]), "s3:PutObject") && st.Resource == "arn:aws:s3:::hcm-tfstate-123456789012-us-east-2/lab09/*.tflock"
    ])
    error_message = "El rol de plan debe poder escribir el archivo de bloqueo (use_lockfile) bajo la raíz del estado."
  }

  assert {
    condition = alltrue([
      for st in jsondecode(aws_iam_role_policy.plan_estado.policy).Statement :
      !(st.Effect == "Allow" && contains(try(tolist(st.Action), [st.Action]), "s3:PutObject") && st.Resource != "arn:aws:s3:::hcm-tfstate-123456789012-us-east-2/lab09/*.tflock")
    ])
    error_message = "El rol de plan no puede escribir nada más que los *.tflock."
  }

  assert {
    condition = anytrue([
      for st in jsondecode(aws_iam_role_policy.plan_estado.policy).Statement :
      st.Sid == "NoLeerOtrosParametros" && st.Effect == "Deny" && anytrue([for r in st.NotResource : endswith(r, ":parameter/hcm-*/*")]) && anytrue([for r in st.NotResource : endswith(r, ":parameter/hcm/*")])
    ])
    error_message = "El plan debe poder leer los parámetros de configuración del proyecto (Terraform los refresca) y ningún otro."
  }
}

run "con_identificador_inmutable_solo_confia_en_ese_prefijo" {
  command = plan

  variables {
    prefijo_sub_github = "repo:AngelTR09@235907005/historial-clinico-mascotas@1408882331"
  }

  assert {
    condition     = strcontains(aws_iam_role.plan.assume_role_policy, "repo:AngelTR09@235907005/historial-clinico-mascotas@1408882331:pull_request")
    error_message = "El rol de plan debe confiar en el sub con identificador inmutable."
  }

  assert {
    condition     = strcontains(aws_iam_role.despliegue["dev"].assume_role_policy, "repo:AngelTR09@235907005/historial-clinico-mascotas@1408882331:environment:dev")
    error_message = "El rol de despliegue debe confiar en el environment dev con el mismo prefijo inmutable."
  }

  assert {
    condition     = !strcontains(aws_iam_role.plan.assume_role_policy, "repo:AngelTR09/historial-clinico-mascotas") && !strcontains(aws_iam_role.despliegue["dev"].assume_role_policy, "repo:AngelTR09/historial-clinico-mascotas")
    error_message = "Con identificador inmutable no se acepta el sub clásico por nombre: un repositorio recreado con el mismo nombre podría usarlo."
  }
}

run "rechaza_un_prefijo_con_comodin" {
  command = plan

  variables {
    prefijo_sub_github = "repo:AngelTR09@*/historial-clinico-mascotas@*"
  }

  expect_failures = [var.prefijo_sub_github]
}

run "rechaza_environment_con_comodin" {
  command = plan

  variables {
    entornos_despliegue = ["dev*"]
  }

  expect_failures = [var.entornos_despliegue]
}

run "rechaza_prefijo_de_estado_con_comodin" {
  command = plan

  variables {
    raiz_estado = "lab09/*"
  }

  expect_failures = [var.raiz_estado]
}

run "rechaza_repositorio_mal_formado" {
  command = plan

  variables {
    repositorio_github = "solo-un-nombre"
  }

  expect_failures = [var.repositorio_github]
}

run "hay_un_rol_aislado_por_entorno" {
  command = plan

  variables {
    entornos_despliegue = ["dev", "qa", "prod"]
  }

  assert {
    condition     = toset(keys(aws_iam_role.despliegue)) == toset(["dev", "qa", "prod"])
    error_message = "Debe haber un rol de despliegue para dev, qa y prod."
  }

  assert {
    condition = alltrue([
      for entorno, rol in aws_iam_role.despliegue :
      rol.name == "lab09-github-actions-${entorno}" && jsondecode(rol.assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == "repo:AngelTR09/historial-clinico-mascotas:environment:${entorno}"
    ])
    error_message = "Cada rol lo asume solo el GitHub Environment de su entorno."
  }

  assert {
    condition = alltrue(flatten([
      for entorno, politica in aws_iam_policy.despliegue : [
        for st in jsondecode(politica.policy).Statement : [
          for r in flatten([st.Resource]) : [
            for otro in setsubtract(["dev", "qa", "prod"], [entorno]) :
            !strcontains(r, "hcm-${otro}-") && !strcontains(r, "/lab09/${otro}/")
          ]
        ] if st.Effect == "Allow"
      ]
    ]))
    error_message = "Ninguna sentencia Allow de un entorno puede nombrar recursos ni estado de otro."
  }

  assert {
    condition = alltrue([
      for entorno, politica in aws_iam_policy.despliegue : anytrue([
        for st in jsondecode(politica.policy).Statement :
        st.Sid == "LeerYEscribirElEstado" && st.Resource == "arn:aws:s3:::hcm-tfstate-123456789012-us-east-2/lab09/${entorno}/terraform.tfstate"
        ]) && anytrue([
        for st in jsondecode(politica.policy).Statement :
        st.Sid == "NoTocarOtroEntorno" && st.Condition.StringNotEquals["aws:ResourceTag/Env"] == [entorno, "bootstrap"]
      ])
    ])
    error_message = "Cada entorno escribe solo su estado y tiene negado lo etiquetado con otro Env."
  }

  assert {
    condition     = alltrue([for politica in aws_iam_policy.despliegue : length(politica.policy) < 6144])
    error_message = "Una política administrada de IAM no puede pasar de 6144 caracteres."
  }
}

run "rechaza_un_entorno_con_guion" {
  command = plan

  variables {
    entornos_despliegue = ["dev", "dev-2"]
  }

  expect_failures = [var.entornos_despliegue]
}

run "prod_no_tiene_rol_hasta_que_se_agregue" {
  command = plan

  assert {
    condition     = toset(keys(aws_iam_role.despliegue)) == toset(["dev", "qa"])
    error_message = "Por defecto solo dev y qa: prod se habilita después de revisar permisos, protección y aprobaciones."
  }
}

run "dev_conserva_sus_nombres_y_su_descripcion" {
  command = plan

  assert {
    condition     = aws_iam_role.despliegue["dev"].name == "lab09-github-actions-dev" && anytrue([for st in jsondecode(aws_iam_policy.despliegue["dev"].policy).Statement : st.Sid == "PasarRolesSoloAEcsLambdaYBackup" && st.Resource == "arn:aws:iam::123456789012:role/hcm-*"])
    error_message = "dev conserva el nombre de su rol y el prefijo hcm de sus recursos."
  }
}

run "dev_tiene_negados_los_nombres_de_qa_prod_y_github" {
  command = plan

  assert {
    condition     = toset(keys(aws_iam_role_policy.despliegue_nombres_ajenos)) == toset(["dev"])
    error_message = "Solo el patrón de dev alcanza nombres ajenos."
  }

  assert {
    condition = alltrue([
      for r in ["arn:aws:iam::123456789012:role/hcm-qa-*", "arn:aws:iam::123456789012:role/hcm-prod-*", "arn:aws:iam::123456789012:role/hcm-github-*", "arn:aws:s3:::hcm-qa-*", "arn:aws:s3:::hcm-prod-*/*"] :
      contains(jsondecode(aws_iam_role_policy.despliegue_nombres_ajenos["dev"].policy).Statement[0].Resource, r)
    ]) && jsondecode(aws_iam_role_policy.despliegue_nombres_ajenos["dev"].policy).Statement[0].Effect == "Deny"
    error_message = "dev tiene negado, aunque su patrón los alcance, lo de qa, lo de prod (aun sin rol) y los roles de GitHub."
  }

  assert {
    condition     = !anytrue([for r in jsondecode(aws_iam_role_policy.despliegue_nombres_ajenos["dev"].policy).Statement[0].Resource : r == "arn:aws:iam::123456789012:role/hcm-*" || r == "arn:aws:s3:::hcm-web-*" || r == "arn:aws:s3:::hcm-evidencias-*"])
    error_message = "La negación no puede tocar los recursos propios de dev."
  }
}

run "sin_dominio_ningun_rol_toca_route53" {
  command = plan

  assert {
    condition     = length(aws_iam_role_policy.despliegue_dns) == 0 && !strcontains(aws_iam_policy.despliegue["dev"].policy, "route53:")
    error_message = "Sin dominio no se concede nada sobre Route 53."
  }
}

run "cada_entorno_escribe_solo_sus_registros" {
  command = plan

  variables {
    entornos_despliegue = ["dev", "qa", "prod"]
    dominio             = "ejemplo.test"
    arn_zona_dns        = "arn:aws:route53:::hostedzone/Z0123456789"
  }

  assert {
    condition     = jsondecode(aws_iam_role_policy.despliegue_dns["dev"].policy).Statement[1].Condition["ForAllValues:StringLike"]["route53:ChangeResourceRecordSetsNormalizedRecordNames"] == ["dev.ejemplo.test", "*.dev.ejemplo.test"]
    error_message = "dev solo escribe dev.<dominio> y lo que cuelga de él."
  }

  assert {
    condition     = jsondecode(aws_iam_role_policy.despliegue_dns["prod"].policy).Statement[1].Condition["ForAllValues:StringLike"]["route53:ChangeResourceRecordSetsNormalizedRecordNames"] == ["ejemplo.test", "origen.ejemplo.test", "_*.ejemplo.test"]
    error_message = "prod escribe la raíz, su origen y las validaciones de certificado."
  }

  assert {
    condition     = alltrue([for p in aws_iam_role_policy.despliegue_dns : jsondecode(p.policy).Statement[1].Resource == "arn:aws:route53:::hostedzone/Z0123456789"])
    error_message = "Solo la zona del proyecto."
  }
}

run "us_east_1_solo_para_certificados_y_waf" {
  command = plan

  assert {
    condition = alltrue([
      for st in jsondecode(aws_iam_policy.despliegue["dev"].policy).Statement :
      toset(flatten([st.Action])) == toset(["acm:*", "wafv2:*"]) if try(st.Condition.StringEquals["aws:RequestedRegion"], "") == "us-east-1"
    ])
    error_message = "En us-east-1 solo se permiten ACM y WAF."
  }

  assert {
    condition     = alltrue([for politica in aws_iam_policy.despliegue : length(politica.policy) < 6144])
    error_message = "Una política administrada de IAM no puede pasar de 6144 caracteres."
  }
}

run "sin_limite_de_permisos_por_defecto" {
  command = plan

  variables {
    entornos_despliegue = ["dev", "qa", "prod"]
  }

  assert {
    condition     = length(aws_iam_policy.limite_permisos) == 0 && !strcontains(aws_iam_policy.despliegue["dev"].policy, "PermissionsBoundary")
    error_message = "Apagado, no se crea el límite ni se exige en el despliegue."
  }

  assert {
    condition     = contains([for s in jsondecode(aws_iam_policy.despliegue["dev"].policy).Statement : s.Sid], "RolesDelProyecto")
    error_message = "Apagado, la política de roles es la de siempre."
  }
}

run "con_el_limite_solo_se_escriben_roles_que_lo_lleven" {
  command = plan

  variables {
    entornos_despliegue  = ["dev", "qa", "prod"]
    usar_limite_permisos = true
  }

  assert {
    condition = alltrue([for politica in aws_iam_policy.despliegue : alltrue([
      for s in jsondecode(politica.policy).Statement : try(s.Condition.StringEquals["iam:PermissionsBoundary"], "") == "arn:aws:iam::123456789012:policy/hcm-limite-permisos"
      if s.Effect == "Allow" && length(setintersection(toset(flatten([s.Action])), toset(["iam:CreateRole", "iam:PutRolePolicy", "iam:AttachRolePolicy", "iam:PutRolePermissionsBoundary", "iam:DeleteRolePolicy"]))) > 0
    ])])
    error_message = "Toda sentencia que crea o escribe roles exige el límite."
  }

  assert {
    condition = alltrue([for politica in aws_iam_policy.despliegue : length([
      for s in jsondecode(politica.policy).Statement : s if s.Effect == "Deny" && contains(["NoQuitarElLimite", "NoTocarLosRolesDeGitHub"], s.Sid)
    ]) == 2])
    error_message = "El despliegue no puede quitar el límite ni tocar los roles de GitHub."
  }

  assert {
    condition     = !contains([for s in jsondecode(aws_iam_policy.despliegue["dev"].policy).Statement : s.Sid], "RolesDelProyecto")
    error_message = "Con el límite no queda ninguna sentencia que escriba roles sin exigirlo."
  }

  assert {
    condition     = alltrue([for a in jsondecode(aws_iam_policy.limite_permisos[0].policy).Statement[0].Action : !startswith(a, "iam:") && !startswith(a, "sts:") && a != "*"])
    error_message = "El límite no incluye IAM, STS ni todo."
  }

  assert {
    condition     = alltrue([for politica in aws_iam_policy.despliegue : length(politica.policy) < 6144]) && length(aws_iam_policy.limite_permisos[0].policy) < 6144
    error_message = "Una política administrada de IAM no puede pasar de 6144 caracteres."
  }
}
