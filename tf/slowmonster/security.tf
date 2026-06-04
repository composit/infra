# Security group rules for slowmonster on the host SG.
# Tailscale gRPC ingress rules (kept as a fallback path) plus public ALB
# ingress rules (added when slowmonster.com / slowmo.sh went live).

resource "aws_security_group_rule" "grpc_prod" {
  type              = "ingress"
  from_port         = var.grpc_port_prod
  to_port           = var.grpc_port_prod
  protocol          = "tcp"
  cidr_blocks       = ["100.64.0.0/10"]
  security_group_id = data.terraform_remote_state.shared.outputs.bastion_security_group_id
  description       = "slowmonster gRPC production via Tailscale"
}

resource "aws_security_group_rule" "grpc_staging" {
  type              = "ingress"
  from_port         = var.grpc_port_staging
  to_port           = var.grpc_port_staging
  protocol          = "tcp"
  cidr_blocks       = ["100.64.0.0/10"]
  security_group_id = data.terraform_remote_state.shared.outputs.bastion_security_group_id
  description       = "slowmonster gRPC staging via Tailscale"
}

# Allow ALB to reach slowmonster on the four app ports.
# These coexist with the Tailscale gRPC rules above; remove the Tailscale
# rules later if/when desired.

resource "aws_security_group_rule" "alb_to_prod_http" {
  type                     = "ingress"
  from_port                = 8080
  to_port                  = 8080
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.alb.id
  security_group_id        = data.terraform_remote_state.shared.outputs.bastion_security_group_id
  description              = "slowmonster prod HTTP from ALB"
}

resource "aws_security_group_rule" "alb_to_stg_http" {
  type                     = "ingress"
  from_port                = 8081
  to_port                  = 8081
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.alb.id
  security_group_id        = data.terraform_remote_state.shared.outputs.bastion_security_group_id
  description              = "slowmonster staging HTTP from ALB"
}

resource "aws_security_group_rule" "alb_to_prod_grpc" {
  type                     = "ingress"
  from_port                = 50051
  to_port                  = 50051
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.alb.id
  security_group_id        = data.terraform_remote_state.shared.outputs.bastion_security_group_id
  description              = "slowmonster prod gRPC from ALB"
}

resource "aws_security_group_rule" "alb_to_stg_grpc" {
  type                     = "ingress"
  from_port                = 50052
  to_port                  = 50052
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.alb.id
  security_group_id        = data.terraform_remote_state.shared.outputs.bastion_security_group_id
  description              = "slowmonster staging gRPC from ALB"
}

resource "aws_security_group_rule" "alb_to_prod_mcp" {
  type                     = "ingress"
  from_port                = 9090
  to_port                  = 9090
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.alb.id
  security_group_id        = data.terraform_remote_state.shared.outputs.bastion_security_group_id
  description              = "slowmonster prod MCP from ALB"
}

resource "aws_security_group_rule" "alb_to_stg_mcp" {
  type                     = "ingress"
  from_port                = 9091
  to_port                  = 9091
  protocol                 = "tcp"
  source_security_group_id = aws_security_group.alb.id
  security_group_id        = data.terraform_remote_state.shared.outputs.bastion_security_group_id
  description              = "slowmonster staging MCP from ALB"
}
