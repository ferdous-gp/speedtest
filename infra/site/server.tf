# One server with a fixed public address, in the account's default VPC.

locals {
  instance_type     = "t4g.small"
  web_ports         = { http = 80, https = 443 }
  registry          = "${var.aws_account_id}.dkr.ecr.${var.region}.amazonaws.com"
  release_parameter = "/${var.name}/release"

  startup_data = templatefile("${path.module}/user-data.sh.tftpl", {
    region            = var.region
    registry          = local.registry
    release_parameter = local.release_parameter
    log_group         = aws_cloudwatch_log_group.site.name
    public_address    = aws_eip.server.public_ip
    os_release        = var.server_os_release
    docker_package    = var.server_docker_package
    compose_version   = var.server_compose_version
    compose_sha256    = var.server_compose_sha256

    # For the first start only. Later releases bring these files in the nginx image.
    # The template adds the last line break, so the files equal those in the image.
    startup_script        = chomp(file("${path.module}/../../scripts/server/startup.sh"))
    update_script         = chomp(file("${path.module}/../../scripts/server/update.sh"))
    certificate_script    = chomp(file("${path.module}/../../scripts/server/certificate.sh"))
    renewal_script        = chomp(file("${path.module}/../../scripts/server/renew-certificate.sh"))
    compose_file          = chomp(file("${path.module}/../../docker/compose.server.yaml"))
    compose_logs_override = chomp(file("${path.module}/../../docker/compose.aws.yaml"))
  })
}

data "aws_vpc" "default" {
  default = true
}

# Some availability zones do not offer every server type.
data "aws_ec2_instance_type_offerings" "server" {
  location_type = "availability-zone"

  filter {
    name   = "instance-type"
    values = [local.instance_type]
  }
}

data "aws_subnets" "public" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }

  filter {
    name   = "default-for-az"
    values = ["true"]
  }

  filter {
    name   = "availability-zone"
    values = data.aws_ec2_instance_type_offerings.server.locations
  }
}

resource "aws_security_group" "server" {
  name        = "${var.name}-server"
  description = "Public web traffic only. Administration uses Session Manager."
  vpc_id      = data.aws_vpc.default.id

  tags = { Name = "${var.name}-server" }
}

resource "aws_vpc_security_group_ingress_rule" "web" {
  for_each = local.web_ports

  security_group_id = aws_security_group.server.id
  description       = "Public ${upper(each.key)}"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = each.value
  to_port           = each.value
}

resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.server.id
  description       = "Packages, images, logs and Session Manager"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# Created on its own, so the address is known before the server first starts.
resource "aws_eip" "server" {
  domain = "vpc"

  tags = { Name = "${var.name}-server" }
}

# Which images should run. The server reads this at first start and at each update.
resource "aws_ssm_parameter" "release" {
  name        = local.release_parameter
  description = "Images the speed test server should run. Not secret."
  type        = "String"
  value = join("\n", [
    "RELEASE_ID=${var.release_id}",
    "NGINX_IMAGE=${var.nginx_image}",
    "LIBRESPEED_IMAGE=${var.librespeed_image}",
  ])
}

resource "aws_instance" "server" {
  ami                         = var.ami_id
  instance_type               = local.instance_type
  subnet_id                   = sort(data.aws_subnets.public.ids)[0]
  vpc_security_group_ids      = [aws_security_group.server.id]
  associate_public_ip_address = true
  iam_instance_profile        = aws_iam_instance_profile.server.name

  user_data_base64 = base64gzip(local.startup_data)

  # A hop limit of 1 keeps the containers away from the server's credentials.
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  # "standard" slows the server down when credits run out, instead of charging.
  credit_specification {
    cpu_credits = "standard"
  }

  root_block_device {
    volume_type           = "gp3"
    volume_size           = 10
    encrypted             = true
    delete_on_termination = true
  }

  tags = { Name = "${var.name}-server" }

  lifecycle {
    # Updates are made on the running server: scripts/server/update.sh takes the
    # images, scripts and container settings from the release. startup.sh and the
    # values in server.env take effect only on a new server, which a new ami_id causes.
    # The Elastic IP takes over the first public address, which must not count
    # as a change.
    ignore_changes = [user_data_base64, associate_public_ip_address]
  }

  # Everything the startup script uses must exist before the server starts.
  depends_on = [
    aws_iam_role_policy.server,
    aws_iam_role_policy_attachment.session_manager,
    aws_ssm_parameter.release,
    aws_vpc_security_group_egress_rule.all,
  ]
}

resource "aws_eip_association" "server" {
  allocation_id = aws_eip.server.id
  instance_id   = aws_instance.server.id
}
