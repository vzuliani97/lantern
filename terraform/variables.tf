variable "region" {
  description = "Sandbox region"
  type        = string
}

variable "name" {
  description = "Prefix for every resource; one environment at a time"
  type        = string
  default     = "lantern"
}

variable "permissions_boundary_arn" {
  description = "Sandbox permissions boundary every IAM role created here must carry"
  type        = string
}

variable "expires_at" {
  description = "ExpiresAt tag: the date by which nothing from this stack may exist"
  type        = string
}

variable "run_id" {
  description = "GitHub run that created the resources"
  type        = string
}

variable "instance_type" {
  description = "Free-tier instance type allowed by the sandbox boundary"
  type        = string
  default     = "t3.micro"
}

variable "vpn_port" {
  description = "WireGuard UDP port, the only inbound port"
  type        = number
  default     = 51820
}

variable "vpn_client_cidrs" {
  description = "Where VPN clients connect from (the runner's /32 in CI)"
  type        = list(string)
}

variable "alarm_email" {
  description = "Optional e-mail for the SNS alarm topic; empty means no subscription"
  type        = string
  default     = ""
}
