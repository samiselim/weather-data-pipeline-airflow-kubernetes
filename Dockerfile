# Custom Airflow image with the Kubernetes provider (needed for KubernetesPodOperator)
FROM apache/airflow:2.7.3-python3.10

USER airflow
RUN pip install --no-cache-dir apache-airflow-providers-cncf-kubernetes
