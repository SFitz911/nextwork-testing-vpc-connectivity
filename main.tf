# ---- Part 1 foundation: VPC + public subnet + internet gateway ----
resource "aws_vpc" "nextwork" {
  cidr_block           = "10.0.0.0/16"   # 65,536 private IPs for everything we build
  enable_dns_hostnames = true
  tags                 = { Name = "NextWork VPC" }
}

data "aws_availability_zones" "available" {}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.nextwork.id
  cidr_block              = "10.0.0.0/24"  # 256 IPs
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = true            # what makes it "public" in practice (plus the IGW route)
  tags                    = { Name = "NextWork Public Subnet" }
}

resource "aws_internet_gateway" "igw" {
  vpc_id = aws_vpc.nextwork.id
  tags   = { Name = "NextWork IG" }
}

# ---- Part 2: route table, security group, network ACL ----
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.nextwork.id
  route {
    cidr_block = "0.0.0.0/0"               # all internet-bound traffic...
    gateway_id = aws_internet_gateway.igw.id # ...goes out through the IGW
  }
  tags = { Name = "NextWork Public Route Table" }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

resource "aws_security_group" "web" {
  name        = "NextWork Security Group"
  description = "A Security Group for the NextWork VPC."
  vpc_id      = aws_vpc.nextwork.id
  ingress {
    description = "HTTP from anywhere"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_network_acl" "public" {
  vpc_id     = aws_vpc.nextwork.id
  subnet_ids = [aws_subnet.public.id]
  ingress {
    rule_no    = 100
    protocol   = "-1"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 0
    to_port    = 0
  }
  egress {
    rule_no    = 100
    protocol   = "-1"
    action     = "allow"
    cidr_block = "0.0.0.0/0"
    from_port  = 0
    to_port    = 0
  }
  tags = { Name = "NextWork Network ACL" }
}

# ---- Part 3: private subnet with its own route table and NACL ----
resource "aws_subnet" "private" {
  vpc_id                  = aws_vpc.nextwork.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = data.aws_availability_zones.available.names[0]
  map_public_ip_on_launch = false
  tags                    = { Name = "NextWork Private Subnet" }
}

resource "aws_route_table" "private" {       # no 0.0.0.0/0 -> IGW route = private
  vpc_id = aws_vpc.nextwork.id
  tags   = { Name = "NextWork Private Route Table" }
}

resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}

resource "aws_network_acl" "private" {
  vpc_id     = aws_vpc.nextwork.id
  subnet_ids = [aws_subnet.private.id]
  # Only traffic from the public subnet may enter; everything else hits the implicit deny.
  ingress {
    rule_no    = 100
    protocol   = "-1"
    action     = "allow"
    cidr_block = "10.0.0.0/24"
    from_port  = 0
    to_port    = 0
  }
  egress {
    rule_no    = 100
    protocol   = "-1"
    action     = "allow"
    cidr_block = "10.0.0.0/24"
    from_port  = 0
    to_port    = 0
  }
  tags = { Name = "NextWork Private NACL" }
}

# ---- Part 4: EC2 instances in the public and private subnets ----
variable "ami_id" {
  description = "Amazon Linux 2023 AMI for your region (moto accepts its built-in sample AMI)"
  type        = string
  default     = "ami-12c6146b"
}

resource "aws_security_group" "private" {
  name        = "NextWork Private Security Group"
  description = "Only the public SG may reach private instances"
  vpc_id      = aws_vpc.nextwork.id
  ingress {
    description     = "SSH from public instances only"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.web.id]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_vpc_security_group_ingress_rule" "web_ssh" {
  security_group_id = aws_security_group.web.id
  description       = "SSH (lock this to your own IP in real life)"
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_instance" "public" {
  ami                    = var.ami_id
  instance_type          = "t2.micro"
  subnet_id              = aws_subnet.public.id
  vpc_security_group_ids = [aws_security_group.web.id]
  tags                   = { Name = "NextWork Public Server" }
}

resource "aws_instance" "private" {
  ami                    = var.ami_id
  instance_type          = "t2.micro"
  subnet_id              = aws_subnet.private.id
  vpc_security_group_ids = [aws_security_group.private.id]
  tags                   = { Name = "NextWork Private Server" }
}

# ---- Part 5: allow ICMP (ping) from the public tier into the private tier ----
resource "aws_vpc_security_group_ingress_rule" "private_icmp" {
  security_group_id            = aws_security_group.private.id
  description                  = "ping from public instances"
  ip_protocol                  = "icmp"
  from_port                    = -1
  to_port                      = -1
  referenced_security_group_id = aws_security_group.web.id
}

output "vpc_id" { value = aws_vpc.nextwork.id }
output "public_subnet_id" { value = aws_subnet.public.id }
output "igw_id" { value = aws_internet_gateway.igw.id }
output "web_sg_id" { value = aws_security_group.web.id }
output "private_subnet_id" { value = aws_subnet.private.id }
output "public_instance_id" { value = aws_instance.public.id }
output "private_instance_id" { value = aws_instance.private.id }
output "private_sg_id" { value = aws_security_group.private.id }
output "public_instance_public_ip" { value = aws_instance.public.public_ip }
