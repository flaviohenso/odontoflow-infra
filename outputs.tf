output "clinical_media_bucket" {
  value = aws_s3_bucket.clinical_media.bucket
}

output "pgbackrest_bucket" {
  value = aws_s3_bucket.pgbackrest.bucket
}

output "db_instance_profile_name" {
  value = aws_iam_instance_profile.db_ec2_profile.name
}
