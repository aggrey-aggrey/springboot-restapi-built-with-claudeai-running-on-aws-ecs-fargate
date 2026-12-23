# terraform/runner/main.tf
#
# On-demand self-hosted GitHub Actions runner on a single EC2 instance.
# Use scripts/runner-up.sh and scripts/runner-down.sh rather than running
# terraform directly; see docs/self-hosted-runner-plan.md.

locals {
  name = "${var.app_name}-gh-runner-${var.environment}"
}

# Latest Ubuntu 24.04 LTS AMI from Canonical
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# Default VPC, so the runner doesn't depend on the application stack
data "aws_vpc" "default" {
  default = true
}

data "aws_subnet" "default" {
  vpc_id            = data.aws_vpc.default.id
  availability_zone = "${var.aws_region}a"
  default_for_az    = true
}

# Security Group: outbound only. The runner polls GitHub, nothing connects in.
resource "aws_security_group" "runner" {
  name        = local.name
  description = "GitHub Actions runner (egress only)"
  vpc_id      = data.aws_vpc.default.id

  egress {
    protocol    = "-1"
    from_port   = 0
    to_port     = 0
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = local.name
  }
}

# IAM Role: SSM Session Manager access only. Add permissions here if jobs
# need to call AWS (e.g. push to ECR or deploy to ECS).
resource "aws_iam_role" "runner" {
  name = local.name

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Principal = {
          Service = "ec2.amazonaws.com"
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.runner.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "runner" {
  name = local.name
  role = aws_iam_role.runner.name
}

# EC2 Instance
resource "aws_instance" "runner" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = var.instance_type
  subnet_id                   = data.aws_subnet.default.id
  vpc_security_group_ids      = [aws_security_group.runner.id]
  iam_instance_profile        = aws_iam_instance_profile.runner.name
  associate_public_ip_address = true

  # The lifetime timer powers the instance off; stop (not terminate) so
  # terraform state stays accurate and runner-down.sh can clean up.
  instance_initiated_shutdown_behavior = "stop"

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.root_volume_size
    encrypted             = true
    delete_on_termination = true
  }

  user_data = templatefile("${path.module}/user-data.sh.tftpl", {
    github_url           = "https://github.com/${var.github_repository}"
    runner_token         = var.runner_token
    runner_name          = local.name
    runner_labels        = join(",", var.runner_labels)
    runner_version       = var.runner_version
    max_lifetime_minutes = var.max_lifetime_hours * 60
  })
  user_data_replace_on_change = true

  tags = {
    Name = local.name
  }

  depends_on = [aws_iam_role_policy_attachment.ssm]
}
