resource "aws_security_group" "this" {
  name        = "${var.name}-task"
  description = "${var.name} tasks. No inbound unless security groups are given for the container port."
  vpc_id      = var.vpc_id

  tags = merge(var.tags, { Name = "${var.name}-task" })
}

resource "aws_vpc_security_group_ingress_rule" "this" {
  for_each = toset(var.ingress_security_group_ids)

  security_group_id            = aws_security_group.this.id
  referenced_security_group_id = each.value
  ip_protocol                  = "tcp"
  from_port                    = var.container_port
  to_port                      = var.container_port
  description                  = "Container port from ${each.value}"
}

# The same security groups reach the port of every additional container that registers with a target group.
resource "aws_vpc_security_group_ingress_rule" "additional" {
  for_each = {
    for p in setproduct(sort([for k, c in var.additional_containers : k if c.target_group_arn != null]), var.ingress_security_group_ids) :
    "${p[0]}/${p[1]}" => { container = p[0], security_group_id = p[1] }
  }

  security_group_id            = aws_security_group.this.id
  referenced_security_group_id = each.value.security_group_id
  ip_protocol                  = "tcp"
  from_port                    = var.additional_containers[each.value.container].port
  to_port                      = var.additional_containers[each.value.container].port
  description                  = "${each.value.container} port from ${each.value.security_group_id}"
}

resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.this.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
  description       = "Egress to the internet and AWS services"
}
