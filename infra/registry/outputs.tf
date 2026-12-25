output "repository_urls" {
  description = "Where each image is pushed."
  value       = { for name, repository in aws_ecr_repository.image : name => repository.repository_url }
}
