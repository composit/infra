# Security group rules for slowmonster gRPC ports on the bastion
# These are added to the bastion SG defined in the shared infrastructure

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
