
# Common Poetry targets
# Phony targets
.PHONY: install install-hooks list check update run dev frontend shell test lint format typecheck venv help docker-build-backend docker-build-frontend docker-build-all docker-run-backend docker-stop docker-login docker-push-backend docker-push-frontend docker-push-all argocd-apply kubectl-status compose-up compose-down docker-run-frontend predict-file predict-files-bulk shutdown-pis bench k3d-up k3d-build k3d-deploy k3d-status k3d-down

POETRY ?= poetry
POETRY_CMD := cd backend && $(POETRY)
POETRY_RUN := cd backend && $(POETRY) run

# Command to run inside the Poetry environment (override when calling: make run CMD="python -m backend")
CMD ?= uvicorn backend.app.app:app --port 8080 --log-config logging_config.json

# Dev server command (override with: make dev CMD_DEV="uvicorn backend.app.app:app --reload")
# GENREFLOW_ENABLE_DOCS is off in the image and turned on here, so /docs is
# available while developing without being served in the cluster.
CMD_DEV ?= GENREFLOW_ENABLE_DOCS=1 uvicorn backend.app.app:app --reload --port 8080 --log-config logging_config.json

# Frontend dev server command (override with: make frontend FRONTEND_CMD="uvicorn app:app --reload --port 3000")
FRONTEND_CMD ?= uvicorn app:app --reload --host 0.0.0.0 --port 3000 --log-config ../logging_config.json
 
# Backend API base URL consumed by the frontend (override per environment)
GENREFLOW_API_BASE_URL ?= http://localhost:8080

# Backend host used by the predict-file curl helper (can be overridden on the make command line)
HOST ?= http://127.0.0.1:8080
# Default top-k for predictions (can be overridden: make predict-file FILE=... TOP_K=5)
TOP_K ?= 3

# Docker image configuration
# IMPORTANT: Set DOCKERHUB_USERNAME to your Docker Hub username
# Usage: make docker-push DOCKERHUB_USERNAME=yourusername
DOCKERHUB_USERNAME ?= luisrr
BACKEND_IMAGE ?= $(DOCKERHUB_USERNAME)/genreflow-backend
FRONTEND_IMAGE ?= $(DOCKERHUB_USERNAME)/genreflow-frontend
BACKEND_CONTAINER ?= genreflow-backend
FRONTEND_CONTAINER ?= genreflow-frontend
IMAGE_TAG ?= $(shell git rev-parse --short HEAD 2>/dev/null || echo "latest")

# Pytest arguments (override with: make test PYTEST_ARGS="-q -k smoke")
PYTEST_ARGS ?= -raq

install:
	$(POETRY_CMD) install --with dev

install-hooks:
	$(POETRY_RUN) pre-commit install

list:
	$(POETRY_CMD) show --tree

check:
	$(POETRY_CMD) check

update:
	$(POETRY_CMD) update

run:
	cd backend && $(POETRY) run sh -c "cd .. && $(CMD)"

dev:
	cd backend && $(POETRY) run sh -c "cd .. && $(CMD_DEV)"

frontend:
	$(POETRY_RUN) sh -c 'cd ../frontend && GENREFLOW_API_BASE_URL="$(GENREFLOW_API_BASE_URL)" $(FRONTEND_CMD)'

bench:
	$(POETRY_RUN) sh -c 'PYTHONPATH=.. python ../scripts/bench_bpm.py $(BENCH_ARGS)'

test:
	$(POETRY_RUN) pytest $(PYTEST_ARGS)

# RUFF_PATHS is "backend ../frontend" from inside backend/. --config is needed
# because ruff finds config by walking up from each file, and there is no
# pyproject.toml above frontend/, so it would otherwise use ruff's defaults.
RUFF_ARGS := --config pyproject.toml . ../frontend

lint:
	$(POETRY_RUN) ruff check $(RUFF_ARGS)

format:
	$(POETRY_RUN) ruff format $(RUFF_ARGS)

# Same paths CI gates on. Tests are excluded in backend/pyproject.toml.
typecheck:
	$(POETRY_RUN) mypy app ../frontend

venv:
	@$(POETRY_CMD) env info --path || (echo "No virtualenv found. Run 'make install' first." && exit 1)

shell:
	@echo "Activating Poetry shell... (use 'exit' to deactivate)"
	@$(POETRY_CMD) shell

# Upload a local audio file to the /predict/file endpoint.
# Usage: make predict-file FILE=/path/to/song.wav [HOST=http://127.0.0.1:8080]
predict-file:
	@if [ -z "$(FILE)" ]; then \
		echo "Usage: make predict-file FILE=/path/to/song.wav [HOST=http://127.0.0.1:8080]"; \
		exit 1; \
	fi
	@echo "Uploading $(FILE) to $(HOST)/predict/file ..."
	@curl -F "file=@$(FILE)" "$(HOST)/predict/file" || (echo "curl failed" && exit 2)

predict-files-bulk:
	@if [ -z "$(FILES)" ] && [ -z "$(FILES_LIST)" ]; then \
		echo "Usage: make predict-files-bulk FILES=\"/path/one.wav\\n/path/two.wav\" [HOST=$(HOST)]"; \
		echo "   or: make predict-files-bulk FILES_LIST=/path/to/list.txt [HOST=$(HOST)]"; \
		echo "FILES/FILES_LIST accept one path per line (preferred). Space-separated lists work if each path is quoted."; \
		exit 1; \
	fi
	@HOST="$(HOST)" FILES="$(FILES)" FILES_LIST="$(FILES_LIST)" python3 scripts/predict_files_bulk.py || (echo "curl failed" && exit 2)

help:
	@echo "Available targets:"
	@echo "  make install     -> create virtualenv and install dependencies via Poetry (with dev extras)"
	@echo "  make install-hooks -> install git pre-commit hooks (format + lint + tests)"
	@echo "  make check       -> run 'poetry check' to validate pyproject.toml and lockfile"
	@echo "  make update      -> update dependencies in pyproject.lock using Poetry"
	@echo "  make list        -> show dependency tree via 'poetry show --tree'"
	@echo "  make run CMD=..  -> run a command inside Poetry's virtualenv (default: $(CMD))"
	@echo "  make dev CMD_DEV=.. -> run development server inside Poetry (default: $(CMD_DEV))"
	@echo "  make frontend GENREFLOW_API_BASE_URL=.. -> run the frontend UI via uvicorn (default backend URL $(GENREFLOW_API_BASE_URL))"
	@echo "  make shell       -> open an interactive Poetry shell (activates venv)"
	@echo "  make test        -> run tests via pytest (poetry run pytest $(PYTEST_ARGS))"
	@echo "  make bench [BENCH_ARGS=--real=PATH] -> benchmark BPM analysis time against the <10s budget"
	@echo "  make lint        -> run ruff over backend and frontend (poetry run ruff check $(RUFF_ARGS))"
	@echo "  make format      -> run ruff formatter over backend and frontend"
	@echo "  make typecheck   -> run mypy over backend/app and frontend, as CI does"
	@echo "  make venv PYTHON=.. -> show poetry venv path or set the environment Python (poetry env use $(PYTHON))"
	@echo "  make docker-build-backend -> build the backend Docker image (BACKEND_IMAGE=$(BACKEND_IMAGE), IMAGE_TAG=$(IMAGE_TAG))"
	@echo "  make docker-build-frontend -> build the frontend Docker image (FRONTEND_IMAGE=$(FRONTEND_IMAGE), IMAGE_TAG=$(IMAGE_TAG))"
	@echo "  make docker-run-backend   -> build and run the backend Docker image (BACKEND_IMAGE=$(BACKEND_IMAGE), CONTAINER_NAME=$(BACKEND_CONTAINER))"
	@echo "  make docker-login -> log in to Docker Hub (interactive)"
	@echo "  make docker-push-backend DOCKERHUB_USERNAME=... [IMAGE_TAG=...] -> build and push backend to Docker Hub"
	@echo "  make docker-push-frontend DOCKERHUB_USERNAME=... [IMAGE_TAG=...] -> build and push frontend to Docker Hub"
	@echo "  make predict-file FILE=.. -> predict genre for an audio file (optional: TOP_K=3, HOST=$(HOST))"
	@echo "  make predict-files-bulk FILES=.. -> predict multiple audio files; supports FILES_LIST=path for long lists (optional: HOST=$(HOST))"
	@echo "  make compose-up   -> start backend and frontend via docker compose"
	@echo "  make compose-down -> stop the docker compose stack"
	@echo "  make argocd-apply -> apply the ArgoCD Application manifests"
	@echo "  make kubectl-status -> show pods/deployments/services in both namespaces"
	@echo "  make shutdown-pis -> gracefully shut down all Raspberry Pi cluster nodes"
	@echo "  make k3d-up       -> create the local k3d stand-in cluster (UI at $(K3D_URL))"
	@echo "  make k3d-deploy   -> build images, sideload them into k3d, apply k8s/overlays/k3d"
	@echo "  make k3d-status   -> show pods/services/ingress in the k3d cluster"
	@echo "  make k3d-down     -> delete the k3d cluster"
	@echo "  make help         -> show this help message"

docker-login:
	@echo "Logging in to Docker Hub..."
	@docker login

docker-build-backend:
	docker buildx build --platform linux/arm64 -t $(BACKEND_IMAGE):$(IMAGE_TAG) -f backend/Dockerfile .

docker-build-frontend:
	docker buildx build --platform linux/arm64 -t $(FRONTEND_IMAGE):$(IMAGE_TAG) -f frontend/Dockerfile .

docker-build-all: docker-build-backend docker-build-frontend

docker-run-backend: docker-build-backend
	docker run --rm -p 8080:8080 -d --name $(BACKEND_CONTAINER) $(BACKEND_IMAGE):$(IMAGE_TAG)

docker-run-frontend: docker-build-frontend
	docker run --rm -p 3000:3000 -d --name $(FRONTEND_CONTAINER) $(FRONTEND_IMAGE):$(IMAGE_TAG)

docker-stop:
	docker stop $(BACKEND_CONTAINER)

docker-push-backend: docker-build-backend
	@if [ -z "$(DOCKERHUB_USERNAME)" ] || [ "$(DOCKERHUB_USERNAME)" = "" ]; then \
		echo "ERROR: DOCKERHUB_USERNAME not set!"; \
		echo "Usage: make docker-push-backend DOCKERHUB_USERNAME=yourusername"; \
		exit 1; \
	fi
	@echo "Pushing $(BACKEND_IMAGE):$(IMAGE_TAG) to Docker Hub..."
	@docker push $(BACKEND_IMAGE):$(IMAGE_TAG)

docker-push-frontend: docker-build-frontend
	@if [ -z "$(DOCKERHUB_USERNAME)" ] || [ "$(DOCKERHUB_USERNAME)" = "" ]; then \
		echo "ERROR: DOCKERHUB_USERNAME not set!"; \
		echo "Usage: make docker-push-frontend DOCKERHUB_USERNAME=yourusername"; \
		exit 1; \
	fi
	@echo "Pushing $(FRONTEND_IMAGE):$(IMAGE_TAG) to Docker Hub..."
	@docker push $(FRONTEND_IMAGE):$(IMAGE_TAG)

docker-push-all: docker-push-backend docker-push-frontend

# Docker compose commands
compose-up:
	docker compose up -d

compose-down:
	docker compose down

#TODO: Add a target to kubeseal the docker hub secret before pushing the YAML to GitHub.

argocd-apply:
	kubectl apply -f k8s/argocd/

kubectl-status:
	@echo "=== Backend ==="
	kubectl get pods,deployments,svc -n genreflow-backend
	@echo ""
	@echo "=== Frontend ==="
	kubectl get pods,deployments,svc -n genreflow-frontend


# Shutdown PIs

shutdown-pis:
	./scripts/shutdown_pis.sh 2>&1


# --- k3d: local stand-in for the Pi cluster ----------------------------------
# Validates manifests, not timings (an M-series core is ~19x a Pi 4 here).
# Images are built locally and sideloaded, so no registry or pull secret is
# involved. Every kubectl call pins K3D_CONTEXT so these targets can never
# touch the home cluster, whatever the current kubeconfig context is.
K3D_CLUSTER ?= genreflow
K3D_CONTEXT := k3d-$(K3D_CLUSTER)
# 8081, not 8080: `make dev` already uses 8080.
K3D_PORT ?= 8081
K3D_URL := http://genreflow.localhost:$(K3D_PORT)
K3D_TAG := k3d
K3D_KUBECTL := kubectl --context $(K3D_CONTEXT)

k3d-up:
	@k3d cluster get $(K3D_CLUSTER) >/dev/null 2>&1 \
		|| k3d cluster create $(K3D_CLUSTER) -p "$(K3D_PORT):80@loadbalancer" --wait

k3d-build:
	docker buildx build --load -t $(BACKEND_IMAGE):$(K3D_TAG) -f backend/Dockerfile .
	docker buildx build --load -t $(FRONTEND_IMAGE):$(K3D_TAG) -f frontend/Dockerfile .
	k3d image import -c $(K3D_CLUSTER) $(BACKEND_IMAGE):$(K3D_TAG) $(FRONTEND_IMAGE):$(K3D_TAG)

# The tag is fixed, so a re-import does not change the pod spec; restart the
# deployments so they pick up the freshly imported images.
k3d-deploy: k3d-up k3d-build
	$(K3D_KUBECTL) apply -k k8s/overlays/k3d
	$(K3D_KUBECTL) -n genreflow-backend rollout restart deployment/genreflow
	$(K3D_KUBECTL) -n genreflow-frontend rollout restart deployment/genreflow-frontend
	$(K3D_KUBECTL) -n genreflow-backend rollout status deployment/genreflow --timeout=180s
	$(K3D_KUBECTL) -n genreflow-frontend rollout status deployment/genreflow-frontend --timeout=120s
	@echo "UI: $(K3D_URL)"

k3d-status:
	$(K3D_KUBECTL) get pods,svc -n genreflow-backend
	$(K3D_KUBECTL) get pods,svc,ingress -n genreflow-frontend

k3d-down:
	k3d cluster delete $(K3D_CLUSTER)
