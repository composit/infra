# ACM certificate covering all four public hostnames as SANs.
# Single regional cert; ALB serves the right one per request via SNI.

resource "aws_acm_certificate" "public" {
  domain_name = "slowmonster.com"

  subject_alternative_names = [
    "staging.slowmonster.com",
    "slowmo.sh",
    "staging.slowmo.sh",
    "mcp.slowmonster.com",
    "staging.mcp.slowmonster.com",
  ]

  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }

  tags = {
    Name        = "slowmonster-public"
    Environment = "shared"
    Project     = "slowmonster"
  }
}

resource "aws_acm_certificate_validation" "public" {
  certificate_arn         = aws_acm_certificate.public.arn
  validation_record_fqdns = [for r in aws_route53_record.cert_validation : r.fqdn]
}
