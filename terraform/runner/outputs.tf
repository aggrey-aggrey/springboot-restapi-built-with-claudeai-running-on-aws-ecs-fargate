# terraform/runner/outputs.tf

output "runner_name" {
  description = "Name the runner registers with in GitHub"
  value       = local.name
}

output "instance_id" {
  description = "EC2 instance ID"
  value       = aws_instance.runner.id
}

output "ssm_session_command" {
  description = "Open a shell on the runner (requires the Session Manager plugin)"
  value       = "aws ssm start-session --target ${aws_instance.runner.id} --region ${var.aws_region}"
}

output "bootstrap_log_command" {
  description = "Show the instance's first-boot log (useful if the runner never comes online)"
  value       = "aws ec2 get-console-output --instance-id ${aws_instance.runner.id} --region ${var.aws_region} --latest --output text"
}
