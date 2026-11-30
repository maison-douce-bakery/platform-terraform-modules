data "aws_region" "current" {}
data "aws_caller_identity" "current" {}

locals {
  container_name = coalesce(var.container_name, var.name)

  secret_arns = distinct(concat(
    [for s in values(var.secrets) : s.secret_arn],
    flatten([for c in values(var.additional_containers) : [for s in values(c.secrets) : s.secret_arn]]),
  ))

  ssm_parameter_arns = distinct(concat(
    values(var.ssm_secrets),
    flatten([for c in values(var.additional_containers) : values(c.ssm_secrets)]),
  ))

  # Secrets Manager and SSM references in one map; the names cannot overlap (validated).
  secret_refs = merge(
    { for k, v in var.secrets : k => v.json_key == null ? v.secret_arn : "${v.secret_arn}:${v.json_key}::" },
    var.ssm_secrets,
  )

  container = merge(
    {
      name        = local.container_name
      image       = var.image
      essential   = true
      environment = [for k in sort(keys(var.environment)) : { name = k, value = var.environment[k] }]
      secrets     = [for k in sort(keys(local.secret_refs)) : { name = k, valueFrom = local.secret_refs[k] }]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.this.name
          awslogs-region        = data.aws_region.current.region
          awslogs-stream-prefix = local.container_name
        }
      }
    },
    var.container_port == null ? {} : { portMappings = [{ containerPort = var.container_port, protocol = "tcp" }] },
    var.command == null ? {} : { command = var.command },
    # ECS Exec sessions need an init process to reap their child processes.
    var.enable_execute_command ? { linuxParameters = { initProcessEnabled = true } } : {},
    length(var.efs_volumes) == 0 ? {} : {
      mountPoints = [
        for k in sort(keys(var.efs_volumes)) : {
          sourceVolume  = k
          containerPath = var.efs_volumes[k].container_path
          readOnly      = var.efs_volumes[k].read_only
        }
      ]
    },
  )

  # The other containers of the task, in name order. Every one is essential: if one stops, ECS replaces the task.
  additional_containers = [
    for k, c in var.additional_containers : merge(
      {
        name        = k
        image       = c.image
        essential   = true
        environment = [for n in sort(keys(c.environment)) : { name = n, value = c.environment[n] }]
        secrets = [
          for n in sort(keys(merge(
            { for sn, sv in c.secrets : sn => sv.secret_arn },
            c.ssm_secrets,
            ))) : {
            name      = n
            valueFrom = contains(keys(c.secrets), n) ? (c.secrets[n].json_key == null ? c.secrets[n].secret_arn : "${c.secrets[n].secret_arn}:${c.secrets[n].json_key}::") : c.ssm_secrets[n]
          }
        ]
        logConfiguration = {
          logDriver = "awslogs"
          options = {
            awslogs-group         = aws_cloudwatch_log_group.this.name
            awslogs-region        = data.aws_region.current.region
            awslogs-stream-prefix = k
          }
        }
      },
      c.port == null ? {} : { portMappings = [{ containerPort = c.port, protocol = "tcp" }] },
      c.command == null ? {} : { command = c.command },
      c.health_check == null ? {} : {
        healthCheck = {
          command     = c.health_check.command
          interval    = c.health_check.interval
          timeout     = c.health_check.timeout
          retries     = c.health_check.retries
          startPeriod = c.health_check.start_period
        }
      },
      length(c.depends_on) == 0 ? {} : { dependsOn = [for d in sort(keys(c.depends_on)) : { containerName = d, condition = c.depends_on[d] }] },
      c.start_timeout == null ? {} : { startTimeout = c.start_timeout },
      var.enable_execute_command ? { linuxParameters = { initProcessEnabled = true } } : {},
    )
  ]

  # Every container that registers a port with a target group, the main one first.
  load_balancers = concat(
    var.target_group_arn == null ? [] : [{ target_group_arn = var.target_group_arn, container_name = local.container_name, container_port = var.container_port }],
    [for k, c in var.additional_containers : { target_group_arn = c.target_group_arn, container_name = k, container_port = c.port } if c.target_group_arn != null],
  )

  # Only ECS in this account may assume the roles (confused deputy protection).
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = { StringEquals = { "aws:SourceAccount" = data.aws_caller_identity.current.account_id } }
    }]
  })
}
