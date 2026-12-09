data "aws_s3_bucket" "access_logs" {
  count  = var.s3_access_log_bucket_name == null ? 0 : 1
  bucket = var.s3_access_log_bucket_name

  lifecycle {
    postcondition {
      condition     = self.region == var.aws_region
      error_message = "The S3 access log destination must be in the deployment Region."
    }
  }
}

resource "aws_s3_bucket_logging" "runbooks" {
  count         = var.s3_access_log_bucket_name == null ? 0 : 1
  bucket        = aws_s3_bucket.runbooks.id
  target_bucket = data.aws_s3_bucket.access_logs[0].bucket
  target_prefix = "s3-access/${var.project_name}/"

  target_object_key_format {
    partitioned_prefix {
      partition_date_source = "EventTime"
    }
  }

  lifecycle {
    precondition {
      condition     = var.s3_access_log_bucket_name != aws_s3_bucket.runbooks.id
      error_message = "Use a separate bucket for S3 server access logs."
    }
  }
}
