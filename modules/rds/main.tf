/**
 * RDS Database Module
 * 
 * Creates an RDS instance with associated security groups, 
 * subnet groups, and parameter groups following organization standards.
 */

terraform {
  required_version = ">= 1.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

# ------------------------------------------------------------------------------
# RDS INSTANCE
# ------------------------------------------------------------------------------

resource "aws_db_instance" "main" {
  identifier = var.identifier

  engine               = var.engine
  engine_version       = var.engine_version
  instance_class       = var.instance_class
  allocated_storage    = var.allocated_storage
  max_allocated_storage = var.max_allocated_storage
  storage_type         = var.storage_type
  storage_encrypted    = true
  kms_key_id           = var.kms_key_id

  db_name  = var.db_name
  username = var.master_username
  password = var.master_password
  port     = var.port

  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.rds.id]
  publicly_accessible    = false
  multi_az               = var.multi_az

  backup_retention_period   = var.backup_retention_period
  backup_window             = var.backup_window
  maintenance_window        = var.maintenance_window
  copy_tags_to_snapshot     = true
  skip_final_snapshot       = var.environment != "production"
  final_snapshot_identifier = var.environment == "production" ? "${var.identifier}-final-snapshot" : null

  performance_insights_enabled          = var.performance_insights_enabled
  performance_insights_retention_period = var.performance_insights_enabled ? 7 : null
  monitoring_interval                   = var.enhanced_monitoring_interval
  monitoring_role_arn                   = var.enhanced_monitoring_interval > 0 ? aws_iam_role.rds_monitoring[0].arn : null
  enabled_cloudwatch_logs_exports       = var.enabled_cloudwatch_logs_exports

  parameter_group_name = aws_db_parameter_group.main.name

  tags = merge(var.tags, {
    Name        = var.identifier
    Environment = var.environment
    Service     = var.service_name
    ManagedBy   = "terraform"
    CreatedBy   = "port-self-service"
  })

  lifecycle {
    prevent_destroy = false
  }
}

# ------------------------------------------------------------------------------
# SUBNET GROUP
# ------------------------------------------------------------------------------

resource "aws_db_subnet_group" "main" {
  name        = "${var.identifier}-subnet-group"
  description = "Subnet group for ${var.identifier}"
  subnet_ids  = var.subnet_ids

  tags = merge(var.tags, {
    Name        = "${var.identifier}-subnet-group"
    Environment = var.environment
  })
}

# ------------------------------------------------------------------------------
# PARAMETER GROUP
# Fix: INC-4821 — connection pool exhaustion on payment-service RDS
# Root cause: max_connections too low for peak traffic; idle connections
# never timed out, exhausting the pool within ~40 min of elevated load.
# Changes: raise max_connections ceiling, enforce idle/wait timeouts,
# and enable tcp_keepalives so stale connections are reaped promptly.
# ------------------------------------------------------------------------------

resource "aws_db_parameter_group" "main" {
  name        = "${var.identifier}-params"
  family      = var.parameter_group_family
  description = "Parameter group for ${var.identifier}"

  dynamic "parameter" {
    for_each = var.parameters
    content {
      name         = parameter.value.name
      value        = parameter.value.value
      apply_method = lookup(parameter.value, "apply_method", "immediate")
    }
  }

  # INC-4821: connection pool exhaustion hotfix
  parameter {
    name         = "max_connections"
    value        = var.max_connections
    apply_method = "immediate"
  }

  parameter {
    name         = "wait_timeout"
    value        = "60"
    apply_method = "immediate"
  }

  parameter {
    name         = "interactive_timeout"
    value        = "60"
    apply_method = "immediate"
  }

  parameter {
    name         = "tcp_keepalives_idle"
    value        = "60"
    apply_method = "immediate"
  }

  tags = merge(var.tags, {
    Name        = "${var.identifier}-params"
    Environment = var.environment
    IncidentFix = "INC-4821"
  })

  lifecycle {
    create_before_destroy = true
  }
}

# ------------------------------------------------------------------------------
# SECURITY GROUP
# ------------------------------------------------------------------------------

resource "aws_security_group" "rds" {
  name        = "${var.identifier}-sg"
  description = "Security group for ${var.identifier} RDS instance"
  vpc_id      = var.vpc_id

  tags = merge(var.tags, {
    Name        = "${var.identifier}-sg"
    Environment = var.environment
  })
}

resource "aws_security_group_rule" "ingress" {
  for_each = { for idx, cidr in var.allowed_cidr_blocks : idx => cidr }

  type              = "ingress"
  from_port         = var.port
  to_port           = var.port
  protocol          = "tcp"
  cidr_blocks       = [each.value]
  security_group_id = aws_security_group.rds.id
  description       = "Allow inbound traffic on port ${var.port}"
}

resource "aws_security_group_rule" "ingress_security_groups" {
  for_each = { for idx, sg in var.allowed_security_group_ids : idx => sg }

  type                     = "ingress"
  from_port                = var.port
  to_port                  = var.port
  protocol                 = "tcp"
  source_security_group_id = each.value
  security_group_id        = aws_security_group.rds.id
  description              = "Allow inbound traffic from security group"
}

# ------------------------------------------------------------------------------
# IAM ROLE FOR ENHANCED MONITORING
# ------------------------------------------------------------------------------

resource "aws_iam_role" "rds_monitoring" {
  count = var.enhanced_monitoring_interval > 0 ? 1 : 0

  name = "${var.identifier}-monitoring-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "monitoring.rds.amazonaws.com"
        }
      }
    ]
  })

  tags = merge(var.tags, {
    Name        = "${var.identifier}-monitoring-role"
    Environment = var.environment
  })
}

resource "aws_iam_role_policy_attachment" "rds_monitoring" {
  count = var.enhanced_monitoring_interval > 0 ? 1 : 0

  role       = aws_iam_role.rds_monitoring[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
}
