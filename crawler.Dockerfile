# Weather crawler image (published as samiselim/weather-crawler)
FROM python:3.12-slim

WORKDIR /app
RUN pip install --no-cache-dir requests pymongo
COPY weather_crawler.py .

# MONGO_URL and WEATHERAPI_KEY are provided at runtime (Kubernetes Secret / docker compose env)
ENV MONGO_URL=mongodb://mongodb.mongodb.svc.cluster.local:27017/

CMD ["python", "weather_crawler.py"]
