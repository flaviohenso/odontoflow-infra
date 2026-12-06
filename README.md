# OdontoFlow Infra (`odontoflow-infra`)

Infraestrutura como Código (**Terraform**) e configurações operacionais (**PostgreSQL 17 + `pgBackRest`**) projetadas com foco extremo em **FinOps na AWS (`us-east-1`)** e **Alta Disponibilidade em horário comercial**.

---

## 1. Arquitetura AWS FinOps (`us-east-1` — Fase 1)

```mermaid
flowchart TB
    Users["Recepção / Dentistas / Webhooks Meta"] --> CF["Cloudflare Free (DNS + WAF + SSL) + CloudFront/S3 (odontoflow-web)"]
    CF --> AppA

    subgraph VPC["AWS VPC us-east-1 (Sem NAT Gateway e Sem ALB na Fase 1)"]
        subgraph AZA["Availability Zone A (24/7)"]
            AppA["EC2 t4g.small (ARM64) - Java 21 + Caddy/Nginx"]
            DB["EC2 t4g.micro (1 GiB RAM + Swap 1 GB) - PostgreSQL 17 + pgBackRest"]
        end

        subgraph AZB["Availability Zone B (Seg-Sáb 07:30-19:30 BRT)"]
            AppB["EC2 t4g.small (Scheduled HA / Spot) - Java 21"]
        end

        AppA -->|"TCP 5432 (SG restrito)"| DB
        AppB -->|"TCP 5432 (SG restrito)"| DB
        AppA -. "Presigned URLs + VPC S3 Gateway (Grátis)" .-> S3Media["S3 clinical-media (GLACIER_IR 180d -> Guarda 20 anos)"]
        DB -. "pgBackRest IAM Role (repo1-s3-key-type=auto)" .-> S3Bkp["S3 pgbackrest (WAL Contínuo + Full/Diff)"]
    end

    ASG["ASG Scheduled Actions"] -. "Scale Up 07:30 / Scale Down 19:30 BRT" .-> AppB
```

---

## 2. Estimativa Transparente de Custos (`us-east-1`)

| Recurso | Especificação | Regime | Estimativa Mensal |
| :--- | :--- | :--- | :--- |
| **EC2 App Fixa (AZ-a)** | `t4g.small` (2 vCPU ARM, 2 GiB RAM) | 24/7 (Webhooks WhatsApp + Add-on 24h) | `~$12,26` (`$0.0168/h`) |
| **EC2 App HA (AZ-b)** | `t4g.small` via Scheduled Scaling | Seg–Sáb `07:30–19:30 BRT` (~312h/mês) | `~$5,25` on-demand *(ou `~$2,00` Spot)* |
| **EC2 Database** | `t4g.micro` (2 vCPU ARM, 1 GiB RAM) | 24/7 | `~$6,13` (`$0.0084/h`) |
| **EBS `gp3` Criptografado** | 20 GB App + 20–30 GB DB | Contínuo | `~$3,20 – $4,00` |
| **Amazon S3 + CloudFront** | SPA + Mídia Clínica + Backups `pgBackRest` | Contínuo | `~$0,50 – $2,00` |
| **Cloudflare Free + VPC S3 Endpoint** | DNS/SSL/WAF + acesso privado S3 | Contínuo | `$0,00` *(economia de `~$50+/mês` vs NAT GW + ALB)* |
| **Observabilidade (Fase 1)** | Grafana Cloud Free (OTLP) + Sentry Free + UptimeRobot/Better Stack | Contínuo | `$0,00` *(0 MB de RAM extra na EC2; migrável para New Relic via env var)* |
| **Total Fase 1** | — | — | **`~$24 – $30 USD/mês`** |

---

## 3. Fluxo de Backup Contínuo e Recuperação PITR (`pgBackRest`)

```mermaid
sequenceDiagram
    participant PG as PostgreSQL 17 (EC2 t4g.micro)
    participant PBR as pgBackRest (process-max=1, lz4)
    participant IAM as EC2 IAM Instance Profile
    participant S3 as S3 Bucket pgbackrest (AES-256)

    PG->>PBR: archive_command (WAL contínuo a cada segmento / 300s)
    PBR->>IAM: Obtém credenciais temporárias (repo1-s3-key-type=auto)
    PBR->>S3: archive-push WAL compactado (lz4)
    Note over PBR,S3: Cron Domingo 03:00 UTC -> Full Backup (retém 2)<br/>Cron Seg-Sáb 03:00 UTC -> Diff Backup (retém 7)
```

---

## 4. Arquivos do Repositório

| Arquivo | Descrição |
| :--- | :--- |
| `main.tf` | Provisiona bucket S3 de mídia clínica (`Block Public Access`, `SSE-S3`, Lifecycle `180d -> GLACIER_IR` para retenção legal de 20 anos), bucket S3 exclusivo de backup `pgBackRest` e IAM Role/Instance Profile (`db_ec2_role`) com permissão mínima no bucket de backup. |
| `variables.tf` | Parametriza `aws_region` (`us-east-1`), `project_name`, `environment`, `db_instance_type` (`t4g.micro`) e `app_instance_type` (`t4g.small`). |
| `outputs.tf` | Exporta nomes dos buckets S3 e do `db_instance_profile_name`. |
| `pgbackrest/pgbackrest.conf` | Configuração `repo1-type=s3`, `repo1-s3-key-type=auto` (zero chaves estáticas), `compress-type=lz4`, `process-max=1` (otimizado para 1 GiB RAM). |
| `pgbackrest/99-odontosaas.conf` | Tuning PostgreSQL 17 para `t4g.micro` (`max_connections=30`, `shared_buffers=256MB`, `effective_cache_size=512MB`, `work_mem=2MB`, `wal_level=replica`, `archive_mode=on`). |
| `.github/workflows/ci.yml` | Validação contínua (`terraform fmt -check`, `terraform init -backend=false`, `terraform validate`). |

---

## 5. Segurança de Rede e Runbook Operacional

* **Zero Chaves Estáticas no Servidor:** A EC2 do banco autentica no S3 via `aws_iam_instance_profile.db_ec2_profile`.
* **Porta 5432 Fechada ao Mundo:** Security Group da EC2 DB aceita TCP `5432` **exclusivamente** do Security Group das EC2 da aplicação Java. Acesso administrativo via **EC2 Instance Connect Endpoint** (sem expor SSH para `0.0.0.0/0`).
* **Swap de Segurança:** Criar arquivo de **1 GB de Swap no EBS** da `t4g.micro` como proteção contra picos de memória durante backups Full.
* **Observabilidade FinOps (Zero Infra Extra):** A API envia métricas, logs JSON (ECS) e traces via **OpenTelemetry (OTLP)** direto para o **Grafana Cloud Free** (sem subir Prometheus/Loki dentro da EC2 `t4g.small`). Em caso de migração futura para **New Relic**, basta trocar `OTEL_EXPORTER_OTLP_ENDPOINT` e `OTEL_EXPORTER_OTLP_HEADERS` na EC2. O monitor de uptime aponta para `GET /actuator/health`.

### Validação Local do Terraform
```bash
terraform fmt -check -recursive
terraform init -backend=false
terraform validate
```

### Runbook de Teste Mensal de Restore (PITR)
```bash
# Em instância temporária com a mesma IAM Role de leitura do S3:
sudo systemctl stop postgresql
sudo rm -rf /var/lib/postgresql/17/main/*
sudo -u postgres pgbackrest --stanza=odontosaas --delta restore
sudo systemctl start postgresql
sudo -u postgres psql -d odontosaas -c "SELECT count(*) FROM clinics; SELECT max(created_at) FROM clinical_evolutions;"
```
