# Versioned agent artifacts, and Terraform state for the per-agent stacks (S3
# native locking). The template retains both buckets when its stack is deleted;
# here, `terraform destroy` deletes them only when they are empty, because
# force_destroy is off.
locals {
  buckets = {
    artifacts = "${local.p}-artifacts-${local.account_id}-${local.region}"
    tfstate   = "${local.p}-tfstate-${local.account_id}-${local.region}"
  }
}

resource "aws_s3_bucket" "this" {
  for_each = local.buckets

  region = var.region
  bucket = each.value
  tags   = local.tags
}

resource "aws_s3_bucket_versioning" "this" {
  for_each = local.buckets

  region = var.region
  bucket = aws_s3_bucket.this[each.key].id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  for_each = local.buckets

  region = var.region
  bucket = aws_s3_bucket.this[each.key].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "this" {
  for_each = local.buckets

  region                  = var.region
  bucket                  = aws_s3_bucket.this[each.key].id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "this" {
  for_each = local.buckets

  region = var.region
  bucket = aws_s3_bucket.this[each.key].id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "artifacts" {
  region = var.region
  bucket = aws_s3_bucket.this["artifacts"].id

  rule {
    id     = "expire-superseded-artifacts"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = var.noncurrent_artifact_retention_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  depends_on = [aws_s3_bucket_versioning.this]
}

resource "aws_s3_bucket_policy" "this" {
  for_each = local.buckets

  region = var.region
  bucket = aws_s3_bucket.this[each.key].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [aws_s3_bucket.this[each.key].arn, "${aws_s3_bucket.this[each.key].arn}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    }]
  })

  # A bucket policy with Principal "*" is checked against the public access block.
  depends_on = [aws_s3_bucket_public_access_block.this]
}
