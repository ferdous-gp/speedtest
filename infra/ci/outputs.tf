output "repository_url" {
  description = "Where the code is pushed."
  value       = aws_codecommit_repository.code.clone_url_http
}

output "project_name" {
  description = "The CodeBuild project that runs the checks."
  value       = aws_codebuild_project.checks.name
}
