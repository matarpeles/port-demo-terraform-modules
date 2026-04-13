/**
 * RDS Database for Ads Service - Production Environment
 * 
 * Provisioned via Port Self-Service
 * Request ID: production-ads-rds-database-20260413093000
 * 
 * ⚠️ PRODUCTION RESOURCE - Requires Platform Team Approval
 */

terraform {
  required_version = ">= 1.0"

  backend "s3" {
    bucket         = "acme-terraform-state"
    key            = "production/ads-service/rds/terraform.tfstate"
    region         = "us-east-1"
    encrypt        = true
    dynamodb_table = "terraform-locks"
  }
}

provider "aws" {
  region = "us-east-1"

  default_tags {
    tags = {
      Environment = "production"
      Service     = "ads"
      ManagedBy   = "terraform"
      CreatedBy   = "port-self-service"
      CostCenter  = "revenue-engineering"
    }
  }
}

# ------------------------------------------------------------------------------
# DATA SOURCES
# ------------------------------------------------------------------------------

data "aws_vpc" "main" {
  tags = {
    Name = "production-vpc"
  }
}

data "aws_subnets" "private" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.main.id]
  }

  tags = {
    Tier = "private"
  }
}

data "aws_security_group" "app" {
  name   = "ads-service-production-sg"
  vpc_id = data.aws_vpc.main.id
}

data "aws_kms_key" "rds" {
  key_id = "alias/rds-production-encryption-key"
}

# ------------------------------------------------------------------------------
# RDS INSTANCE - PRODUCTION CONFIGURATION
# ------------------------------------------------------------------------------

module "ads_rds" {
  source = "../../../modules/rds"

  identifier   = "ads-db-production"
  environment  = "production"
  service_name = "ads"

  # Network
  vpc_id     = data.aws_vpc.main.id
  subnet_ids = data.aws_subnets.private.ids

  # Engine
  engine                 = "postgres"
  engine_version         = "15.4"
  parameter_group_family = "postgres15"

  # Instance - Production sizing
  instance_class        = "db.r6g.large"      # Production-grade instance
  allocated_storage     = 100                  # Higher initial storage
  max_allocated_storage = 500                  # Room to grow
  storage_type          = "gp3"
  multi_az              = true                 # HA enabled for production

  # Database
  db_name         = "ads"
  master_username = "ads_admin"
  master_password = var.db_password

  # Backup - Production retention
  backup_retention_period = 30                 # 30 days for production
  backup_window           = "02:00-03:00"
  maintenance_window      = "sun:03:00-sun:04:00"

  # Security
  kms_key_id                 = data.aws_kms_key.rds.arn
  allowed_security_group_ids = [data.aws_security_group.app.id]

  # Monitoring - Enhanced for production
  performance_insights_enabled    = true
  enhanced_monitoring_interval    = 30         # More frequent monitoring
  enabled_cloudwatch_logs_exports = ["postgresql", "upgrade"]

  # Parameters optimized for production workload
  parameters = [
    {
      name  = "log_statement"
      value = "ddl"                            # Only log DDL in production
    },
    {
      name  = "log_min_duration_statement"
      value = "500"                            # Log queries > 500ms
    },
    {
      name  = "shared_preload_libraries"
      value = "pg_stat_statements"
    },
    {
      name  = "max_connections"
      value = "200"                            # Higher connection limit
    },
    {
      name  = "work_mem"
      value = "256000"                         # 256MB work memory
    }
  ]

  tags = {
    Tier           = "Customer Facing"
    CostCenter     = "revenue-engineering"
    RequestedBy    = "matar@getport.io"
    ApprovedBy     = "platform-team@getport.io"
    ChangeRequest  = "CHG0012345"
    Compliance     = "SOC2"
  }
}

# ------------------------------------------------------------------------------
# READ REPLICA FOR REPORTING (Production Only)
# ------------------------------------------------------------------------------

resource "aws_db_instance" "replica" {
  identifier = "ads-db-production-replica"

  # Replica configuration
  replicate_source_db = module.ads_rds.db_instance_id
  instance_class      = "db.r6g.medium"
  
  # Storage inherits from primary
  storage_encrypted = true
  kms_key_id        = data.aws_kms_key.rds.arn

  # Network
  vpc_security_group_ids = [module.ads_rds.db_security_group_id]
  publicly_accessible    = false

  # No backups on replica (handled by primary)
  backup_retention_period = 0
  skip_final_snapshot     = true

  # Monitoring
  performance_insights_enabled          = true
  performance_insights_retention_period = 7
  monitoring_interval                   = 60
  monitoring_role_arn                   = aws_iam_role.rds_monitoring.arn

  tags = {
    Name        = "ads-db-production-replica"
    Environment = "production"
    Service     = "ads"
    Purpose     = "reporting"
    ManagedBy   = "terraform"
  }
}

# IAM role for replica monitoring
resource "aws_iam_role" "rds_monitoring" {
  name = "ads-db-production-replica-monitoring"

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
}

resource "aws_iam_role_policy_attachment" "rds_monitoring" {
  role       = aws_iam_role.rds_monitoring.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
}

# ------------------------------------------------------------------------------
# OUTPUTS
# ------------------------------------------------------------------------------

output "db_endpoint" {
  description = "The connection endpoint for the primary RDS instance"
  value       = module.ads_rds.db_instance_endpoint
}

output "db_replica_endpoint" {
  description = "The connection endpoint for the read replica"
  value       = aws_db_instance.replica.endpoint
}

output "db_port" {
  description = "The port the database is listening on"
  value       = module.ads_rds.db_instance_port
}

output "db_name" {
  description = "The name of the database"
  value       = module.ads_rds.db_instance_name
}

output "db_security_group_id" {
  description = "Security group ID for the database"
  value       = module.ads_rds.db_security_group_id
}
