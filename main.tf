terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }
}

provider "aws" {
  region = var.aws_region
}

# 1. Bucket S3 Clínico (Bloqueio público + Lifecycle 180d -> GLACIER_IR para guarda legal de 20 anos)
resource "aws_s3_bucket" "clinical_media" {
  bucket = "${var.project_name}-clinical-media-${var.environment}-${var.aws_region}"
}

resource "aws_s3_bucket_public_access_block" "clinical_media" {
  bucket                  = aws_s3_bucket.clinical_media.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "clinical_media" {
  bucket = aws_s3_bucket.clinical_media.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "clinical_media" {
  bucket = aws_s3_bucket.clinical_media.id
  rule {
    id     = "legal-retention-20y"
    status = "Enabled"
    filter {}
    transition {
      days          = 180
      storage_class = "GLACIER_IR"
    }
  }
}

# 2. Bucket S3 exclusivo para backups contínuos pgBackRest (WAL + Full/Diff)
resource "aws_s3_bucket" "pgbackrest" {
  bucket = "${var.project_name}-pgbackrest-${var.environment}-${var.aws_region}"
}

resource "aws_s3_bucket_public_access_block" "pgbackrest" {
  bucket                  = aws_s3_bucket.pgbackrest.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "pgbackrest" {
  bucket = aws_s3_bucket.pgbackrest.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# 3. IAM Role e Instance Profile para EC2 PostgreSQL 17 + pgBackRest (repo1-s3-key-type=auto)
data "aws_iam_policy_document" "ec2_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "db_ec2_role" {
  name               = "${var.project_name}-db-ec2-role-${var.environment}"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume_role.json
}

data "aws_iam_policy_document" "pgbackrest_s3_policy" {
  statement {
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = [aws_s3_bucket.pgbackrest.arn]
  }
  statement {
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.pgbackrest.arn}/*"]
  }
}

resource "aws_iam_role_policy" "pgbackrest_s3" {
  name   = "pgbackrest-s3-access"
  role   = aws_iam_role.db_ec2_role.id
  policy = data.aws_iam_policy_document.pgbackrest_s3_policy.json
}

resource "aws_iam_instance_profile" "db_ec2_profile" {
  name = "${var.project_name}-db-ec2-profile-${var.environment}"
  role = aws_iam_role.db_ec2_role.name
}
