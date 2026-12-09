# One public subnet and no NAT gateway: the instance needs outbound HTTPS (packages, SSM, CloudWatch, S3) and
# nothing inbound except WireGuard. A gateway endpoint keeps S3 traffic on the AWS network for free.
resource "aws_vpc" "this" {
  cidr_block           = "10.40.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = var.name }
}

resource "aws_default_security_group" "locked" {
  # The default security group allows all traffic between its members; empty it so nothing can use it by accident.
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.name}-default-locked" }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = var.name }
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.this.id
  cidr_block              = "10.40.1.0/24"
  availability_zone       = "${var.region}a"
  map_public_ip_on_launch = false
  tags                    = { Name = "${var.name}-public" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }
  tags = { Name = "${var.name}-public" }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${var.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.public.id]
  tags              = { Name = "${var.name}-s3" }
}

resource "aws_flow_log" "vpc" {
  # Rejected packets only: enough to show the scans that the security group dropped, at almost no log volume.
  log_destination          = aws_cloudwatch_log_group.flow.arn
  iam_role_arn             = aws_iam_role.flow_logs.arn
  traffic_type             = "REJECT"
  max_aggregation_interval = 60
  vpc_id                   = aws_vpc.this.id
}

resource "aws_security_group" "node" {
  name        = "${var.name}-node"
  description = "WireGuard in from the VPN clients only; no SSH; HTTPS and DNS out"
  vpc_id      = aws_vpc.this.id

  ingress {
    description = "WireGuard"
    from_port   = var.vpn_port
    to_port     = var.vpn_port
    protocol    = "udp"
    cidr_blocks = var.vpn_client_cidrs
  }

  egress {
    description = "HTTPS to AWS APIs and package mirrors"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "HTTP for the Amazon Linux package mirrors"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "WireGuard replies to the VPN clients"
    from_port   = 0
    to_port     = 65535
    protocol    = "udp"
    cidr_blocks = var.vpn_client_cidrs
  }

  tags = { Name = "${var.name}-node" }
}
