variable "aws_region" {
  description = "Região AWS inicial (FinOps)"
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Prefixo padrão dos recursos"
  type        = string
  default     = "odontosaas"
}

variable "environment" {
  description = "Ambiente (prod, staging)"
  type        = string
  default     = "prod"
}

variable "db_instance_type" {
  description = "Instância EC2 ARM para PostgreSQL 17 + pgBackRest"
  type        = string
  default     = "t4g.micro"
}

variable "app_instance_type" {
  description = "Instância EC2 ARM para aplicação Java 21"
  type        = string
  default     = "t4g.small"
}
