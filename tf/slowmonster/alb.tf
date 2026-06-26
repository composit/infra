# Internet-facing ALB fronting slowmonster.
# Listener on :443 (multi-SAN ACM cert) serves the web (slowmonster.com) and MCP hosts.
# A second listener on :8443 (same cert) serves the slowmo.sh / staging.slowmo.sh gRPC hosts.
# Host-header rules route to target groups, each pointing at the host instance on a
# different port (HTTP for prod/staging web, gRPC for prod/staging API, HTTP for MCP).

resource "aws_security_group" "alb" {
  name        = "slowmonster-alb"
  description = "Security group for the slowmonster public ALB"
  vpc_id      = data.terraform_remote_state.shared.outputs.vpc_id

  ingress {
    from_port        = 80
    to_port          = 80
    protocol         = "tcp"
    cidr_blocks      = ["0.0.0.0/0"]
    ipv6_cidr_blocks = ["::/0"]
    description      = "HTTP from the world (redirected to HTTPS)"
  }

  ingress {
    from_port        = 443
    to_port          = 443
    protocol         = "tcp"
    cidr_blocks      = ["0.0.0.0/0"]
    ipv6_cidr_blocks = ["::/0"]
    description      = "HTTPS from the world"
  }

  ingress {
    from_port        = 8443
    to_port          = 8443
    protocol         = "tcp"
    cidr_blocks      = ["0.0.0.0/0"]
    ipv6_cidr_blocks = ["::/0"]
    description      = "HTTPS gRPC (slowmo.sh) from the world"
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Egress to ALB targets and AWS APIs"
  }

  tags = {
    Name    = "slowmonster-alb"
    Project = "slowmonster"
  }
}

resource "aws_lb" "public" {
  name               = "slowmonster-public"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = data.terraform_remote_state.shared.outputs.public_subnet_ids

  # IPv4-only — the shared VPC's public subnets don't have IPv6 CIDR blocks.
  # Switch to "dualstack" if/when the shared VPC gets IPv6.
  ip_address_type            = "ipv4"
  drop_invalid_header_fields = true

  tags = {
    Name    = "slowmonster-public"
    Project = "slowmonster"
  }
}

# --- Target groups ---

resource "aws_lb_target_group" "prod_http" {
  name        = "slowmonster-prod-http"
  port        = 8080
  protocol    = "HTTP"
  target_type = "instance"
  vpc_id      = data.terraform_remote_state.shared.outputs.vpc_id

  health_check {
    path                = "/healthz"
    matcher             = "200"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  tags = {
    Project     = "slowmonster"
    Environment = "prod"
  }
}

resource "aws_lb_target_group" "stg_http" {
  name        = "slowmonster-stg-http"
  port        = 8081
  protocol    = "HTTP"
  target_type = "instance"
  vpc_id      = data.terraform_remote_state.shared.outputs.vpc_id

  health_check {
    path                = "/healthz"
    matcher             = "200"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  tags = {
    Project     = "slowmonster"
    Environment = "staging"
  }
}

resource "aws_lb_target_group" "prod_grpc" {
  name             = "slowmonster-prod-grpc"
  port             = 50051
  protocol         = "HTTP"
  protocol_version = "GRPC"
  target_type      = "instance"
  vpc_id           = data.terraform_remote_state.shared.outputs.vpc_id

  health_check {
    path                = "/grpc.health.v1.Health/Check"
    matcher             = "0"
    protocol            = "HTTP"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  tags = {
    Project     = "slowmonster"
    Environment = "prod"
  }
}

resource "aws_lb_target_group" "stg_grpc" {
  name             = "slowmonster-stg-grpc"
  port             = 50052
  protocol         = "HTTP"
  protocol_version = "GRPC"
  target_type      = "instance"
  vpc_id           = data.terraform_remote_state.shared.outputs.vpc_id

  health_check {
    path                = "/grpc.health.v1.Health/Check"
    matcher             = "0"
    protocol            = "HTTP"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  tags = {
    Project     = "slowmonster"
    Environment = "staging"
  }
}

# --- Target attachments ---

resource "aws_lb_target_group_attachment" "prod_http" {
  target_group_arn = aws_lb_target_group.prod_http.arn
  target_id        = data.terraform_remote_state.shared.outputs.host_instance_id
  port             = 8080
}

resource "aws_lb_target_group_attachment" "stg_http" {
  target_group_arn = aws_lb_target_group.stg_http.arn
  target_id        = data.terraform_remote_state.shared.outputs.host_instance_id
  port             = 8081
}

resource "aws_lb_target_group_attachment" "prod_grpc" {
  target_group_arn = aws_lb_target_group.prod_grpc.arn
  target_id        = data.terraform_remote_state.shared.outputs.host_instance_id
  port             = 50051
}

resource "aws_lb_target_group_attachment" "stg_grpc" {
  target_group_arn = aws_lb_target_group.stg_grpc.arn
  target_id        = data.terraform_remote_state.shared.outputs.host_instance_id
  port             = 50052
}

# --- Listeners ---

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.public.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate_validation.public.certificate_arn

  default_action {
    type = "fixed-response"

    fixed_response {
      content_type = "text/plain"
      message_body = "not found"
      status_code  = "404"
    }
  }

  tags = {
    Project = "slowmonster"
  }
}

resource "aws_lb_listener" "grpc" {
  load_balancer_arn = aws_lb.public.arn
  port              = 8443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate_validation.public.certificate_arn

  default_action {
    type = "fixed-response"

    fixed_response {
      content_type = "text/plain"
      message_body = "not found"
      status_code  = "404"
    }
  }

  tags = {
    Project = "slowmonster"
  }
}

resource "aws_lb_listener" "http_redirect" {
  load_balancer_arn = aws_lb.public.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"

    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }

  tags = {
    Project = "slowmonster"
  }
}

# --- Listener rules (host-header routing) ---

resource "aws_lb_listener_rule" "prod_http" {
  listener_arn = aws_lb_listener.https.arn
  priority     = 100

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.prod_http.arn
  }

  condition {
    host_header {
      values = ["slowmonster.com"]
    }
  }
}

resource "aws_lb_listener_rule" "stg_http" {
  listener_arn = aws_lb_listener.https.arn
  priority     = 110

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.stg_http.arn
  }

  condition {
    host_header {
      values = ["staging.slowmonster.com"]
    }
  }
}

resource "aws_lb_listener_rule" "prod_grpc" {
  listener_arn = aws_lb_listener.grpc.arn
  priority     = 120

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.prod_grpc.arn
  }

  condition {
    host_header {
      values = ["slowmo.sh"]
    }
  }
}

resource "aws_lb_listener_rule" "stg_grpc" {
  listener_arn = aws_lb_listener.grpc.arn
  priority     = 130

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.stg_grpc.arn
  }

  condition {
    host_header {
      values = ["staging.slowmo.sh"]
    }
  }
}

# --- MCP target groups ---

resource "aws_lb_target_group" "prod_mcp" {
  name        = "slowmonster-prod-mcp"
  port        = 9090
  protocol    = "HTTP"
  target_type = "instance"
  vpc_id      = data.terraform_remote_state.shared.outputs.vpc_id

  health_check {
    path                = "/.well-known/oauth-protected-resource"
    matcher             = "200"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  tags = {
    Project     = "slowmonster"
    Environment = "prod"
  }
}

resource "aws_lb_target_group" "stg_mcp" {
  name        = "slowmonster-stg-mcp"
  port        = 9091
  protocol    = "HTTP"
  target_type = "instance"
  vpc_id      = data.terraform_remote_state.shared.outputs.vpc_id

  health_check {
    path                = "/.well-known/oauth-protected-resource"
    matcher             = "200"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  tags = {
    Project     = "slowmonster"
    Environment = "staging"
  }
}

# --- MCP target attachments ---

resource "aws_lb_target_group_attachment" "prod_mcp" {
  target_group_arn = aws_lb_target_group.prod_mcp.arn
  target_id        = data.terraform_remote_state.shared.outputs.host_instance_id
  port             = 9090
}

resource "aws_lb_target_group_attachment" "stg_mcp" {
  target_group_arn = aws_lb_target_group.stg_mcp.arn
  target_id        = data.terraform_remote_state.shared.outputs.host_instance_id
  port             = 9091
}

# --- MCP listener rules ---

resource "aws_lb_listener_rule" "prod_mcp" {
  listener_arn = aws_lb_listener.https.arn
  priority     = 140

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.prod_mcp.arn
  }

  condition {
    host_header {
      values = ["mcp.slowmonster.com"]
    }
  }
}

resource "aws_lb_listener_rule" "stg_mcp" {
  listener_arn = aws_lb_listener.https.arn
  priority     = 150

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.stg_mcp.arn
  }

  condition {
    host_header {
      values = ["staging.mcp.slowmonster.com"]
    }
  }
}
