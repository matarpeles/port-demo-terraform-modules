/**
 * RDS Database for Ads Service - Staging Environment
 * 
 * Provisioned via Port Self-Service
 * Request ID: staging-ads-rds-database-20260413090300
 */

terraform {
  required_version = ">= 1.0"

  backend "s3" {
    bucket         = "acme-terraform-state"
    key            = "staging/ads-service/rds/terraform.tfstate"
    region         = "us-east-1"
    encrypt        = true
    dynamodb_table = "terraform-locks"
  }
}

provider "aws" {
  region = "us-east-1"

  default_tags {
    tags = {
      Environment = "staging"
      Service     = "ads"
      ManagedBy   = "terraform"
      CreatedBy   = "port-self-service"
    }
  }
}

# ------------------------------------------------------------------------------
# DATA SOURCES
# ------------------------------------------------------------------------------

data "aws_vpc" "main" {
  tags = {
    Name = "staging-vpc"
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
  name   = "ads-service-staging-sg"
  vpc_id = data.aws_vpc.main.id
}

data "aws_kms_key" "rds" {
  key_id = "alias/rds-encryption-key"
}

# ------------------------------------------------------------------------------
# RDS INSTANCE
# ------------------------------------------------------------------------------

module "ads_rds" {
  source = "../../../modules/rds"

  identifier   = "ads-db-staging"
  environment  = "staging"
  service_name = "ads"

  # Network
  vpc_id     = data.aws_vpc.main.id
  subnet_ids = data.aws_subnets.private.ids

  # Engine
  engine                 = "postgres"
  engine_version         = "15.4"
  parameter_group_family = "postgres15"

  # Instance
  instance_class        = "db.t3.medium"
  allocated_storage     = 20
  max_allocated_storage = 100
  storage_type          = "gp3"
  multi_az              = false  # Staging doesn't need Multi-AZ

  # Database
  db_name         = "ads"
  master_username = "ads_admin"
  master_password = var.db_password

  # Backup
  backup_retention_period = 7
  backup_window           = "03:00-04:00"
  maintenance_window      = "sun:04:00-sun:05:00"

  # Security
  kms_key_id                 = data.aws_kms_key.rds.arn
  allowed_security_group_ids = [data.aws_security_group.app.id]

  # Monitoring
  performance_insights_enabled    = true
  enhanced_monitoring_interval    = 60
  enabled_cloudwatch_logs_exports = ["postgresql", "upgrade"]

  # Parameters for optimized performance
  parameters = [
    {
      name  = "log_statement"
      value = "all"
    },
    {
      name  = "log_min_duration_statement"
      value = "1000"  # Log queries taking more than 1 second
    },
    {
      name  = "shared_preload_libraries"
      value = "pg_stat_statements"
    }
  ]

  tags = {
    Tier        = "Customer Facing"
    CostCenter  = "engineering"
    RequestedBy = "matar@getport.io"
  }
}

# ------------------------------------------------------------------------------
# OUTPUTS
# ------------------------------------------------------------------------------

output "db_endpoint" {
  description = "The connection endpoint for the RDS instance"
  value       = module.ads_rds.db_instance_endpoint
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
