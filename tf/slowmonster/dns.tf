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

# Apex and staging-subdomain ALIAS records → ALB.
# IPv4 (A) and IPv6 (AAAA) for each.

resource "aws_route53_record" "slowmonster_com_a" {
  zone_id = aws_route53_zone.slowmonster_com.zone_id
  name    = "slowmonster.com"
  type    = "A"

  alias {
    name                   = aws_lb.public.dns_name
    zone_id                = aws_lb.public.zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "slowmonster_com_aaaa" {
  zone_id = aws_route53_zone.slowmonster_com.zone_id
  name    = "slowmonster.com"
  type    = "AAAA"

  alias {
    name                   = aws_lb.public.dns_name
    zone_id                = aws_lb.public.zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "staging_slowmonster_com_a" {
  zone_id = aws_route53_zone.slowmonster_com.zone_id
  name    = "staging.slowmonster.com"
  type    = "A"

  alias {
    name                   = aws_lb.public.dns_name
    zone_id                = aws_lb.public.zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "staging_slowmonster_com_aaaa" {
  zone_id = aws_route53_zone.slowmonster_com.zone_id
  name    = "staging.slowmonster.com"
  type    = "AAAA"

  alias {
    name                   = aws_lb.public.dns_name
    zone_id                = aws_lb.public.zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "slowmo_sh_a" {
  zone_id = aws_route53_zone.slowmo_sh.zone_id
  name    = "slowmo.sh"
  type    = "A"

  alias {
    name                   = aws_lb.public.dns_name
    zone_id                = aws_lb.public.zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "slowmo_sh_aaaa" {
  zone_id = aws_route53_zone.slowmo_sh.zone_id
  name    = "slowmo.sh"
  type    = "AAAA"

  alias {
    name                   = aws_lb.public.dns_name
    zone_id                = aws_lb.public.zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "staging_slowmo_sh_a" {
  zone_id = aws_route53_zone.slowmo_sh.zone_id
  name    = "staging.slowmo.sh"
  type    = "A"

  alias {
    name                   = aws_lb.public.dns_name
    zone_id                = aws_lb.public.zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "staging_slowmo_sh_aaaa" {
  zone_id = aws_route53_zone.slowmo_sh.zone_id
  name    = "staging.slowmo.sh"
  type    = "AAAA"

  alias {
    name                   = aws_lb.public.dns_name
    zone_id                = aws_lb.public.zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "mcp_slowmonster_com_a" {
  zone_id = aws_route53_zone.slowmonster_com.zone_id
  name    = "mcp.slowmonster.com"
  type    = "A"

  alias {
    name                   = aws_lb.public.dns_name
    zone_id                = aws_lb.public.zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "mcp_slowmonster_com_aaaa" {
  zone_id = aws_route53_zone.slowmonster_com.zone_id
  name    = "mcp.slowmonster.com"
  type    = "AAAA"

  alias {
    name                   = aws_lb.public.dns_name
    zone_id                = aws_lb.public.zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "staging_mcp_slowmonster_com_a" {
  zone_id = aws_route53_zone.slowmonster_com.zone_id
  name    = "staging.mcp.slowmonster.com"
  type    = "A"

  alias {
    name                   = aws_lb.public.dns_name
    zone_id                = aws_lb.public.zone_id
    evaluate_target_health = false
  }
}

resource "aws_route53_record" "staging_mcp_slowmonster_com_aaaa" {
  zone_id = aws_route53_zone.slowmonster_com.zone_id
  name    = "staging.mcp.slowmonster.com"
  type    = "AAAA"

  alias {
    name                   = aws_lb.public.dns_name
    zone_id                = aws_lb.public.zone_id
    evaluate_target_health = false
  }
}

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
