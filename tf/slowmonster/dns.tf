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

# DNS validation records for the public ACM cert.
# Each cert SAN gets one CNAME validation record on the matching zone.

locals {
  cert_validation_options = {
    for opt in aws_acm_certificate.public.domain_validation_options :
    opt.domain_name => {
      name   = opt.resource_record_name
      type   = opt.resource_record_type
      record = opt.resource_record_value
      zone_id = (
        endswith(opt.domain_name, "slowmo.sh")
        ? aws_route53_zone.slowmo_sh.zone_id
        : aws_route53_zone.slowmonster_com.zone_id
      )
    }
  }
}

resource "aws_route53_record" "cert_validation" {
  for_each = local.cert_validation_options

  allow_overwrite = true
  name            = each.value.name
  records         = [each.value.record]
  ttl             = 60
  type            = each.value.type
  zone_id         = each.value.zone_id
}
