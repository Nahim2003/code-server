data "aws_route53_zone" "nahim_dev" {
  name         = "nahim-dev.com"
  private_zone = false
}

resource "aws_route53_record" "codeserver" {
  zone_id = data.aws_route53_zone.nahim_dev.id
  name    = "tm.nahim-dev.com"
  type    = "A"

  alias {
    name                   = module.alb.alb_dns_name
    zone_id                = module.alb.alb_zone_id
    evaluate_target_health = false
  }
}