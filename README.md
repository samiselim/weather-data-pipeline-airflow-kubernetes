# Weather Data Pipeline: Airflow on Kubernetes

**A scheduled data-collection pipeline that pulls weather readings from three public APIs every 5 minutes and stores them in MongoDB, running on a self-managed Kubernetes (RKE2) cluster whose platform services are deployed with Terraform + Helm.**

[![CI](https://github.com/samiselim/weather-data-pipeline-airflow-kubernetes/actions/workflows/ci.yml/badge.svg)](https://github.com/samiselim/weather-data-pipeline-airflow-kubernetes/actions/workflows/ci.yml)
![License: MIT](https://img.shields.io/badge/license-MIT-blue)

```mermaid
flowchart LR
    subgraph RKE2["RKE2 cluster (1 server + 1 agent, CentOS 9 VMs)"]
        direction LR
        subgraph ns_af[namespace: airflow]
            sched[Airflow scheduler<br/>DAG weather_k8s_dag<br/>every 5 min] -->|KubernetesPodOperator| pod[weather-crawler pod]
            pg[(PostgreSQL<br/>Airflow metadata)]
        end
        subgraph ns_db[namespace: mongodb]
            mongo[(MongoDB<br/>weather.data)]
        end
        rancher[Rancher<br/>+ cert-manager]
        lp[local-path<br/>StorageClass]
    end

    pod -->|GET| apis["wttr.in · Open-Meteo · WeatherAPI"]
    pod -->|insert_one| mongo
    sched --- pg
    tf[Terraform + Helm provider] -->|helm_release| sched
    tf -->|helm_release| mongo
    tf -->|helm_release| rancher
    secret[[K8s Secret<br/>weather-secrets]] -.->|WEATHERAPI_KEY| pod
```

![Crawler demo: two runs stored in MongoDB](docs/demo.gif)

## Problem

Collecting data on a schedule sounds simple until it has to keep running: cron jobs on a VM fail silently, have no retries and no history. This project runs the job the way a data platform would. Airflow schedules and retries it, every run happens in a clean, isolated Kubernetes pod, and the results go to a database.

## Architecture

| Component | How it's deployed | Notes |
|---|---|---|
| Kubernetes | RKE2 installed manually on two CentOS 9 VMs (server + agent) | Storage via the `local-path` provisioner ([`sc.yaml`](sc.yaml)) |
| Rancher + cert-manager + Let's Encrypt issuer | Terraform `helm_release` / `kubectl_manifest` ([`main.tf`](main.tf)) | Cluster management UI |
| MongoDB | Terraform → Bitnami Helm chart, standalone, 1 Gi persistent volume | |
| Apache Airflow | Terraform → official Helm chart + [`airflow-values.yaml`](airflow-values.yaml) | LocalExecutor, PostgreSQL metadata DB, DAGs mounted from a hostPath |
| Airflow image | [`Dockerfile`](Dockerfile) | Adds `apache-airflow-providers-cncf-kubernetes` |
| Crawler | [`weather_crawler.py`](weather_crawler.py), [`crawler.Dockerfile`](crawler.Dockerfile) | Python + requests + pymongo |
| Schedule | [`weather_dag.py`](weather_dag.py) | `*/5 * * * *`, 1 retry, pod deleted after each run |

## Tech stack

Kubernetes (RKE2) · Rancher · cert-manager · Terraform (Helm, Kubernetes, kubectl providers) · Helm · Apache Airflow 2.7 · KubernetesPodOperator · MongoDB · PostgreSQL · Python · Docker

## How it works

1. Terraform (run on the RKE2 server, using `/etc/rancher/rke2/rke2.yaml`) installs cert-manager, Rancher, MongoDB and Airflow as Helm releases.
2. Every 5 minutes the Airflow scheduler starts the `weather_k8s_dag`, which launches a fresh `weather-crawler` pod.
3. The crawler queries **wttr.in**, **Open-Meteo** and **WeatherAPI** (key injected from a Kubernetes Secret). Each source is wrapped in its own try/except with a timeout, so one failing API never loses the whole reading.
4. One document per run (`timestamp` + the three readings) is inserted into `weather.data`. The pod is then deleted and its logs stay in Airflow.

## Quickstart

**Local demo (verified, Docker only):**

```bash
git clone https://github.com/samiselim/weather-data-pipeline-airflow-kubernetes && cd weather-data-pipeline-airflow-kubernetes
docker compose up -d mongo
docker compose run --rm crawler            # optionally: WEATHERAPI_KEY=<key> docker compose run --rm crawler
docker compose exec mongo mongosh weather --eval 'db.data.find().sort({timestamp:-1}).limit(1)'
docker compose down -v
```

**On a cluster** (needs RKE2 / any cluster + kubeconfig; untested in this refresh):

```bash
kubectl apply -f sc.yaml
terraform init && terraform apply -var acme_email=you@example.com   # edit the S3 backend in main.tf first
kubectl create secret generic weather-secrets -n airflow --from-literal=WEATHERAPI_KEY=<key>
# copy weather_dag.py to /mnt/airflow-dags on the node (hostPath mounted by airflow-values.yaml)
```

<!-- TODO(sami): confirm how airflow-values.yaml was passed to the Helm release (main.tf only uses `set` blocks), and the exact steps you used to build/push samiselim/custom-mongodb. -->

## Screenshots (from the running cluster)

| All pods running (k9s) | Airflow DAG | Successful runs | Stored documents |
|---|---|---|---|
| ![k9s](images/k9s-cluster-pods.png) | ![DAG](images/airflow-dags.png) | ![runs](images/airflow-dag-runs.png) | ![mongo](images/mongodb-weather-documents.png) |

## Engineering decisions

- **KubernetesPodOperator instead of running code inside Airflow workers:** the crawler has its own image and dependencies, every run starts clean, and Airflow only orchestrates.
- **Everything platform-level is Terraform-managed Helm releases:** the cluster's services can be rebuilt from one `terraform apply` instead of a list of `helm install` commands.
- **Fault-isolated sources:** each API call is independent, so a reading is still stored when one provider is down or the key is missing.
- **Self-managed RKE2 on VMs:** a realistic on-prem / edge setup (no managed control plane), with Rancher for visibility.
- **Secrets out of the DAG:** the API key lives in a Kubernetes Secret and is mounted as an env var at pod start.

## What I'd improve next

- Turn on MongoDB authentication and move the Airflow/PostgreSQL passwords (currently chart `set` values) into Kubernetes Secrets.
- Ship DAGs with git-sync instead of a hostPath, so DAG changes deploy without touching the node.
- Validate and normalise readings into a typed schema (and add a time-series collection / indexes) before storing.
- Alerting on failed DAG runs (Airflow callbacks → Slack/email).

## License

[MIT](LICENSE)
