# Terraform Modules

Infrastructure as Code modules for cloud resource provisioning.

## Structure

```
.
├── modules/
│   ├── rds/           # RDS Database module
│   ├── s3/            # S3 Bucket module
│   └── ec2/           # EC2 Instance module
└── environments/
    ├── development/
    ├── staging/
    └── production/
```

## Usage

These modules are used by Port's self-service workflows to provision cloud resources.

## Contributing

All changes must go through a Pull Request and be reviewed by the Platform team.
