# Public DNS for slowmonster.
# Two zones: slowmonster.com (web/auth surface) and slowmo.sh (gRPC surface).
# Registrar stays at Namecheap; Route53 hosts the zones.

resource "aws_route53_zone" "slowmonster_com" {
  name = "slowmonster.com."

  tags = {
    Name        = "slowmonster.com"
    Environment = "shared"
    Project     = "slowmonster"
  }
}

resource "aws_route53_zone" "slowmo_sh" {
  name = "slowmo.sh."

  tags = {
    Name        = "slowmo.sh"
    Environment = "shared"
    Project     = "slowmonster"
  }
}

# ALIAS records pointing at the ALB are added once the ALB exists (Task 14).
# ACM cert DNS validation records are added alongside the cert (Task 11).
