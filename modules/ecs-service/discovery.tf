# ECS registers the private IP of each running task as an A record and removes it when the task stops.
resource "aws_service_discovery_service" "this" {
  count = var.service_discovery == null ? 0 : 1

  name = var.service_discovery.name

  dns_config {
    namespace_id   = var.service_discovery.namespace_id
    routing_policy = "MULTIVALUE"

    dns_records {
      ttl  = 10
      type = "A"
    }
  }

  # ECS reports the health of each task. AWS always returns 1; leaving it unset differs from that on every plan and forces a new service.
  health_check_custom_config {
    failure_threshold = 1
  }

  tags = var.tags
}
