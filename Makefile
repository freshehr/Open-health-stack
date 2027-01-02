# freshehr-open-health-stack — one entrypoint for all three IaC layers.
# Run `make help` for the list.

SHELL := /bin/bash
DOCKER_DIR := docker
CHART := charts/health-stack
NS := health-stack

# Which chart values file to use for the helm targets (hetzner|dev).
ENV ?= hetzner
# Only one cloud is supported (Hetzner k3s); see terraform/envs/.
TF_ENV := terraform/envs/hetzner

# GHCR namespace + tag for the three custom images (see `make images`).
IMAGE_ORG ?= ghcr.io/freshehr
IMAGE_TAG ?= latest

# For a comma inside a function call.
, := ,

# Extra args for `docker compose`.
PROFILE ?=
# FEDERATION=1 adds Unio (federation gateway + console), Idem (PIX manager) and
# ehrbase2 (a second CDR) to the stack. Pass it to up, wait, template, smoke,
# verify and versions alike. Unio and Idem each need a licence, in
# docker/unio/license/ and docker/idem/license/.
FEDERATION ?=
# BETTER=1 adds a second community: Better's CDR as the third one, with an Idem of its
# own. It turns on FEDERATION=1. Pass it to the same targets. It needs a licence in
# docker/better/license/, and `docker login hub.better.care` first.
BETTER ?=
ifeq ($(BETTER),1)
override FEDERATION := 1
endif
export FEDERATION
export BETTER
# The organisations HAPI has patients of: parts of docker/hapi/application.yml, and the
# tenants that hapi-tenants makes. Without federation it has no tenants.
ifeq ($(FEDERATION),1)
export HAPI_PROFILES := federation,ehrbase2$(if $(filter 1,$(BETTER)),$(,)better)
export HAPI_TENANTS := 1:org-a 2:org-b$(if $(filter 1,$(BETTER)), 3:org-c)
endif
# Whether Idem looks for patients without a BSN at community 2, which needs its Idem.
export IDEM_DISCOVERY_ENABLED := $(if $(filter 1,$(BETTER)),true,false)
# nginx's https ports for Unio and the Idems, or nothing.
export NGINX_INTERNAL_CONF := $(if $(filter 1,$(FEDERATION)),internal.conf,internal-off.conf)
# What nginx shows at /. The front page links to Unio and Idem, so only with FEDERATION=1.
export NGINX_FRONT_PAGE := $(if $(filter 1,$(FEDERATION)),../$(CHART)/config/landing.html,./nginx/routes.html)
FEDERATION_PROFILE := --profile federation
BETTER_PROFILE := --profile better
# An explicit -f disables compose's automatic override merging, so include the
# dev override ourselves when it exists (rename it to .disabled to run
# prod-like — same contract as running `docker compose` from docker/ directly).
OVERRIDE := $(wildcard $(DOCKER_DIR)/docker-compose.override.yml)
COMPOSE := docker compose -f $(DOCKER_DIR)/docker-compose.yml $(if $(OVERRIDE),-f $(OVERRIDE)) $(if $(filter 1,$(FEDERATION)),$(FEDERATION_PROFILE)) $(if $(filter 1,$(BETTER)),$(BETTER_PROFILE)) $(PROFILE)

.DEFAULT_GOAL := help

## ── Layer 1: docker-compose ──────────────────────────────────────────────────

.PHONY: env
env: ## Create docker/.env from .env.example if missing
	@test -f $(DOCKER_DIR)/.env || (cp .env.example $(DOCKER_DIR)/.env && echo "Created $(DOCKER_DIR)/.env — edit it before 'make up'.")

.PHONY: certs
certs: $(if $(filter 1,$(FEDERATION)),internal-certs) ## Generate self-signed dev TLS certs for the compose nginx
	openssl req -x509 -newkey rsa:2048 -nodes -days 365 \
		-keyout $(DOCKER_DIR)/nginx/certs/tls.key \
		-out    $(DOCKER_DIR)/nginx/certs/tls.crt \
		-subj   "/CN=localhost" \
		-addext "subjectAltName=DNS:localhost,IP:127.0.0.1"
	@echo "Wrote $(DOCKER_DIR)/nginx/certs/tls.{crt,key}"

# With FEDERATION=1: the certificate of nginx's internal https port, and the trust
# store that makes Unio accept it. Only made when missing: a new certificate would
# leave a running Unio with the wrong trust store. The trust store needs keytool,
# which the Unio image has.
INTERNAL_CERTS := $(DOCKER_DIR)/nginx/certs
UNIO_IMAGE = $(shell sed -n 's/^ *image: *\(syntaric\/unio:[^ ]*\).*/\1/p' $(DOCKER_DIR)/docker-compose.yml)

# For patient discovery between the two Idems, which calls idem2 directly: the client
# certificate of community 1's Idem, and the server certificate of community 2's. Each
# trusts exactly the other's. Idem doesn't run as root, so it has to be able to read
# the keys.
IDEM_CERTS := $(DOCKER_DIR)/idem/certs

.PHONY: internal-certs
internal-certs: $(INTERNAL_CERTS)/internal.crt $(INTERNAL_CERTS)/internal-trust.p12 $(IDEM_CERTS)/gateway.crt $(IDEM_CERTS)/idem2.crt

$(IDEM_CERTS)/gateway.crt:
	@mkdir -p $(IDEM_CERTS)
	openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
		-keyout $(IDEM_CERTS)/gateway.key -out $@ \
		-subj "/O=Community 1/CN=gateway" -addext "extendedKeyUsage=clientAuth"
	@chmod a+r $(IDEM_CERTS)/gateway.key

$(IDEM_CERTS)/idem2.crt:
	@mkdir -p $(IDEM_CERTS)
	openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
		-keyout $(IDEM_CERTS)/idem2.key -out $@ \
		-subj "/CN=idem2" -addext "subjectAltName=DNS:idem2" -addext "extendedKeyUsage=serverAuth"
	@chmod a+r $(IDEM_CERTS)/idem2.key

$(INTERNAL_CERTS)/internal.crt:
	@mkdir -p $(INTERNAL_CERTS)
	openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
		-keyout $(INTERNAL_CERTS)/internal.key -out $@ \
		-subj "/CN=nginx" -addext "subjectAltName=DNS:nginx"

$(INTERNAL_CERTS)/internal-trust.p12: $(INTERNAL_CERTS)/internal.crt
	@rm -f $@
	docker run --rm --network none --user "$$(id -u):$$(id -g)" -v "$(abspath $(INTERNAL_CERTS)):/certs" \
		--entrypoint keytool $(UNIO_IMAGE) -importcert -noprompt -alias nginx \
		-file /certs/internal.crt -keystore /certs/internal-trust.p12 -storetype PKCS12 -storepass changeit

.PHONY: build
build: ## Build the custom images: hapi (fetches the interceptor JAR) + hades (fetches the upstream JAR)
	$(COMPOSE) build hapi hades

.PHONY: up
up: env licenses certs ## Bring up the whole compose stack (8 services; FEDERATION=1 adds Unio, Idem + a second EHRbase, BETTER=1 also Better's CDR and an Idem for it)
	$(COMPOSE) up -d

# The licences that the services of this stack don't start without. Checked here because
# Docker would make a directory of a missing file, and the errors don't say so.
LICENSES := openfhir/license/openfhir-license.json \
	$(if $(filter 1,$(FEDERATION)),unio/license/license.jwt idem/license/license.jwt) \
	$(if $(filter 1,$(BETTER)),better/license/BetterEhrServer.license)

.PHONY: licenses
licenses:
	@missing=0; \
	for f in $(LICENSES); do \
		test -f "$(DOCKER_DIR)/$$f" || { echo "ERROR: missing licence $(DOCKER_DIR)/$$f"; missing=1; }; \
	done; \
	[ "$$missing" = 0 ] || { echo "README.md says where to get each of them."; exit 1; }
	@# Idem doesn't run as root, and it gets the directory, so it has to be able to read both.
	$(if $(filter 1,$(FEDERATION)),@chmod a+rX $(DOCKER_DIR)/idem/license $(DOCKER_DIR)/idem/license/license.jwt)

.PHONY: down
down: ## Stop the compose stack (keeps volumes)
	@# Always with both profiles, or their containers would be left running.
	$(COMPOSE) $(FEDERATION_PROFILE) $(BETTER_PROFILE) down

.PHONY: destroy
destroy: ## Stop the compose stack AND delete volumes (data loss)
	$(COMPOSE) $(FEDERATION_PROFILE) $(BETTER_PROFILE) down -v

.PHONY: ps
ps: ## Show compose service status
	$(COMPOSE) ps

.PHONY: logs
logs: ## Tail logs from all compose services
	$(COMPOSE) logs -f --tail=100

.PHONY: config
config: ## Validate + render the merged compose config
	$(COMPOSE) config

.PHONY: images
images: ## Build all three custom images (IMAGE_ORG/IMAGE_TAG override the defaults)
	@# hapi-openfhir fetches the interceptor JAR at build time from the pinned
	@# GitHub release asset (Dockerfile ARG INTERCEPTOR_VERSION); nothing to stage.
	docker build -t $(IMAGE_ORG)/hapi-openfhir:$(IMAGE_TAG) $(DOCKER_DIR)/hapi
	docker build -f $(DOCKER_DIR)/openfhir/bootstrap.Dockerfile -t $(IMAGE_ORG)/fhirconnect-eps-mappings:$(IMAGE_TAG) $(DOCKER_DIR)/openfhir
	@# hades: the upstream JAR version is pinned by the Dockerfile's ARG
	@# HADES_VERSION/HADES_SHA256; IMAGE_TAG stays the team's release tag.
	docker build -t $(IMAGE_ORG)/hades:$(IMAGE_TAG) $(DOCKER_DIR)/hades
	@echo "Built: $(IMAGE_ORG)/hapi-openfhir:$(IMAGE_TAG)  $(IMAGE_ORG)/fhirconnect-eps-mappings:$(IMAGE_TAG)  $(IMAGE_ORG)/hades:$(IMAGE_TAG)"

.PHONY: images-push
images-push: images ## Build then push the custom images to GHCR (needs `docker login ghcr.io` with a PAT that has write:packages)
	docker push $(IMAGE_ORG)/hapi-openfhir:$(IMAGE_TAG)
	docker push $(IMAGE_ORG)/fhirconnect-eps-mappings:$(IMAGE_TAG)
	docker push $(IMAGE_ORG)/hades:$(IMAGE_TAG)

.PHONY: token
token: ## Print a Bearer access token from Keycloak (client_credentials, api-client)
	@# sed extraction, not jq: keep the Makefile free of extra host dependencies.
	@#
	@# The openFHIR per-API scopes are OPTIONAL client scopes (attaching custom
	@# scopes as defaults at realm-import time detaches the built-ins and the
	@# token loses realm_access.roles — the EHRbase USER role), so they must be
	@# requested explicitly via scope=. Requesting them costs nothing for the
	@# EHRbase/HAPI routes, which ignore the scope claim.
	@curl -sS -X POST http://localhost:8081/auth/realms/freshehr/protocol/openid-connect/token \
		-d grant_type=client_credentials \
		-d client_id=$${KC_API_CLIENT_ID:-api-client} \
		-d client_secret=$${KC_API_CLIENT_SECRET:-dev-api-client-secret} \
		--data-urlencode "scope=$${KC_TOKEN_SCOPES:-opt.c opt.r opt.u opt.d fc.c fc.r fc.u fc.d conceptmap.c conceptmap.r conceptmap.u conceptmap.d openfhir.map openfhir.insights}" \
	| sed -n 's/.*"access_token":"\([^"]*\)".*/\1/p'

.PHONY: template
template: ## Upload every operational template (OPT) in the bootstrap dir into every CDR (required once per fresh CDR)
	@# openFHIR bootstraps the OPTs into its own store, but EHRbase needs them too —
	@# without them a composition store fails with 422 "Could not retrieve template
	@# for template Id: <id>". Idempotent: re-uploading an existing template
	@# returns 409, which is fine.
	@#
	@# Loops over the directory rather than naming one file: docker/openfhir/bootstrap
	@# is the single source of truth feeding openFHIR, EHRbase and the UI, and it now
	@# carries more than one template. Adding an OPT there must not also require
	@# editing this target.
	@#
	@# Routed through nginx (https, -k: self-signed dev cert) with a Bearer token —
	@# EHRbase runs as an OAuth2 resource server (SECURITY_AUTHTYPE=OAUTH).
	@TOKEN=$$($(MAKE) --no-print-directory token); \
	[ -n "$$TOKEN" ] || { echo "ERROR: could not fetch a token from Keycloak (is the stack up?)"; exit 1; }; \
	for cdr in ehrbase $(if $(filter 1,$(FEDERATION)),ehrbase2) $(if $(filter 1,$(BETTER)),better); do \
		found=0; \
		for opt in "$(DOCKER_DIR)"/openfhir/bootstrap/*.opt; do \
			[ -e "$$opt" ] || continue; \
			found=1; \
			printf '  %s -> %s HTTP ' "$$(basename "$$opt")" "$$cdr"; \
			curl -sSk -H "Authorization: Bearer $$TOKEN" \
				-X POST "https://localhost/$$cdr/rest/openehr/v1/definition/template/adl1.4" \
				-H 'Content-Type: application/xml' -H 'Accept: application/xml' \
				--data-binary @"$$opt" \
				-o /dev/null -w '%{http_code}\n'; \
		done; \
		[ "$$found" = 1 ] || echo "  (no *.opt in $(DOCKER_DIR)/openfhir/bootstrap)"; \
		echo "  templates in $$cdr:"; curl -sSk -H "Authorization: Bearer $$TOKEN" \
			-H 'Accept: application/json' \
			"https://localhost/$$cdr/rest/openehr/v1/definition/template/adl1.4"; \
		echo; \
	done

.PHONY: unio-registry
unio-registry: ## Load the CDRs and communities (docker/unio/registry.json, with BETTER=1 also registry-better.json) into Unio (required once per fresh stack with FEDERATION=1)
	@# Idempotent: the import updates or creates rows and never deletes any, so
	@# sources added by hand in the console survive.
	@#
	@# An import can't contain secrets, so the one that Unio asks each Idem with is
	@# stored by a second call. That call replaces the whole community, hence the
	@# sed: it takes the one community in each file.
	@TOKEN=$$(curl -sS -X POST http://localhost:8081/auth/realms/unio-operators/protocol/openid-connect/token \
		-d grant_type=client_credentials -d client_id=unio-registry \
		-d client_secret=$${UNIO_REGISTRY_CLIENT_SECRET:-dev-unio-registry-client-secret} \
		| sed -n 's/.*"access_token":"\([^"]*\)".*/\1/p'); \
	[ -n "$$TOKEN" ] || { echo "ERROR: could not fetch a unio-operators token from Keycloak (is the stack up?)"; exit 1; }; \
	for file in registry $(if $(filter 1,$(BETTER)),registry-better); do \
		code=$$(curl -sSk -X POST https://localhost/unio/admin/registry/import -H "Authorization: Bearer $$TOKEN" \
			-H 'Content-Type: application/json' --data-binary @$(DOCKER_DIR)/unio/$$file.json \
			-o /dev/null -w '%{http_code}'); \
		echo "  import of $$file.json -> HTTP $$code"; \
		case "$$code" in 2*) ;; *) echo "ERROR: registry import failed (HTTP $$code) — is Unio running (make up FEDERATION=1)?"; exit 1;; esac; \
		community=$$(tr -d '\n' < $(DOCKER_DIR)/unio/$$file.json | sed 's/.*"communities": *\[ *\({[^]]*[^ ]\) *}  *\].*/\1/'); \
		id=$$(printf '%s' "$$community" | sed 's/.*"communityId": *"\([^"]*\)".*/\1/'); \
		code=$$(printf '%s,"oauthClientSecret":"%s"}' "$$community" "$${KC_UNIO_CLIENT_SECRET:-dev-unio-client-secret}" \
			| curl -sSk -X PUT "https://localhost/unio/admin/registry/communities/$$id" -H "Authorization: Bearer $$TOKEN" \
				-H 'Content-Type: application/json' --data-binary @- -o /dev/null -w '%{http_code}'); \
		echo "  client secret of community $$id -> HTTP $$code"; \
		case "$$code" in 2*) ;; *) echo "ERROR: could not store the client secret (HTTP $$code); without it Unio can't ask Idem"; exit 1;; esac; \
	done

.PHONY: bootstrap
bootstrap: ## Make openFHIR re-scan its bootstrap dir (no restart needed)
	@# BootstrapController rescans openfhir.bootstrap.dir in place: new files are
	@# created, changed files updated, unchanged ones skipped. This is what picks up
	@# a mapping YAML or an OPT added after the engine started — `make template` only
	@# loads EHRbase, which knows nothing about FHIR Connect.
	@#
	@# RESOLVED (verified 2026-08-31 against a running engine): $$bootstrap scans
	@# only *.yml and *.opt — the ledger shows MODEL/CONTEXT/OPT rows but zero
	@# CONCEPTMAP rows, and a mapping run then fails with "No such id: null,
	@# url: ... ConceptMap exists. Terminology translation not possible." The
	@# `conceptmaps` target below (once removed on the opposite assumption) is
	@# therefore required and runs as part of this target.
	@#
	@# NOTE (openfhir.protected): with the engine as a resource server, data
	@# loaded via these authenticated calls lands under the token's `tenant`
	@# claim (freshehr). The engine's own STARTUP bootstrap runs outside any
	@# request context, writes under the internal fallback tenant, and is
	@# invisible to freshehr callers — this target is the canonical loading path.
	@TOKEN=$$($(MAKE) --no-print-directory token); \
	[ -n "$$TOKEN" ] || { echo "ERROR: could not fetch a token from Keycloak (is the stack up?)"; exit 1; }; \
	code=$$(curl -sSk -H "Authorization: Bearer $$TOKEN" -X POST 'https://localhost/openfhir/$$bootstrap' \
		-o /dev/null -w '%{http_code}'); \
	echo "  bootstrap -> HTTP $$code"; \
	case "$$code" in 2*) ;; *) echo "ERROR: \$$bootstrap failed (HTTP $$code)"; exit 1;; esac
	@$(MAKE) --no-print-directory conceptmaps

.PHONY: conceptmaps
conceptmaps: ## Load the *_conceptmap.json terminology maps into openFHIR
	@# $$bootstrap only scans *.yml and *.opt, so the ConceptMaps sitting next to the
	@# mappers are never loaded by it (verified — see the bootstrap target). Without
	@# them a mapping run fails with "No such id: null, url: ... ConceptMap exists.
	@# Terminology translation not possible."
	@#
	@# Idempotent, but noisily so: re-posting an existing map answers 500 with
	@# "ConceptMap with this url ... already exists", not a 409. That is a conflict,
	@# not a failure, so it is reported as "already loaded" rather than being allowed
	@# to look like a broken bootstrap.
	@TOKEN=$$($(MAKE) --no-print-directory token); \
	[ -n "$$TOKEN" ] || { echo "ERROR: could not fetch a token from Keycloak (is the stack up?)"; exit 1; }; \
	fail=0; \
	for cm in $$(find "$(DOCKER_DIR)/openfhir/bootstrap" -name '*_conceptmap.json' | sort); do \
		body=$$(curl -sSk -X POST https://localhost/openfhir/terminology/fhir/ConceptMap \
			-H "Authorization: Bearer $$TOKEN" \
			-H 'Content-Type: application/json' --data-binary @"$$cm" \
			-w '\n%{http_code}'); \
		code=$$(printf '%s' "$$body" | tail -n1); \
		case "$$code" in \
			2*) status="loaded";; \
			*) case "$$body" in \
				*"already exists"*) status="already loaded";; \
				*) status="FAILED (HTTP $$code)"; fail=1;; \
			esac;; \
		esac; \
		printf '  %-46s %s\n' "$$(basename "$$cm")" "$$status"; \
	done; \
	exit $$fail

.PHONY: smoke
smoke: ## Auth matrix against the running stack: data routes must 401 bare / 200 with a Bearer token; health + discovery stay public
	@TOKEN=$$($(MAKE) --no-print-directory token); \
	[ -n "$$TOKEN" ] || { echo "FAIL: no token from Keycloak (is the stack up?)"; exit 1; }; \
	fail=0; \
	for r in fhir/metadata ehrbase/rest/status openfhir/fc/context terminology/fhir/metadata $(if $(filter 1,$(FEDERATION)),ehrbase2/rest/status) $(if $(filter 1,$(BETTER)),better/rest/openehr/v1/definition/template/adl1.4); do \
		no=$$(curl -sk -o /dev/null -w '%{http_code}' "https://localhost/$$r"); \
		ok=$$(curl -sk -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $$TOKEN" "https://localhost/$$r"); \
		[ "$$no" = 401 ] && [ "$$ok" = 200 ] && verdict=OK || { verdict=FAIL; fail=1; }; \
		printf '  %-30s bare:%s (want 401)  bearer:%s (want 200)  %s\n' "/$$r" "$$no" "$$ok" "$$verdict"; \
	done; \
	health=$$(curl -sk -o /dev/null -w '%{http_code}' https://localhost/openfhir/health); \
	[ "$$health" = 200 ] && verdict=OK || { verdict=FAIL; fail=1; }; \
	printf '  %-30s bare:%s (want 200, permitAll)  %s\n' "/openfhir/health" "$$health" "$$verdict"; \
	disc=$$(curl -sk -o /dev/null -w '%{http_code}' https://localhost/auth/realms/freshehr/.well-known/openid-configuration); \
	[ "$$disc" = 200 ] && verdict=OK || { verdict=FAIL; fail=1; }; \
	printf '  %-30s %s (want 200)  %s\n' "OIDC discovery" "$$disc" "$$verdict"; \
	if [ "$(FEDERATION)" = 1 ]; then \
		no=$$(curl -sk -o /dev/null -w '%{http_code}' https://localhost/unio/admin/registry); \
		clin=$$(curl -sk -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $$TOKEN" https://localhost/unio/admin/registry); \
		[ "$$no" = 401 ] && [ "$$clin" = 401 ] && verdict=OK || { verdict=FAIL; fail=1; }; \
		printf '  %-30s bare:%s (want 401)  freshehr token:%s (want 401)  %s\n' "/unio/admin/registry" "$$no" "$$clin" "$$verdict"; \
		no=$$(curl -sk -o /dev/null -w '%{http_code}' https://localhost/unio/v1/definition/query/smoke); \
		ok=$$(curl -sk -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $$TOKEN" https://localhost/unio/v1/definition/query/smoke); \
		[ "$$no" = 401 ] && [ "$$ok" = 404 ] && verdict=OK || { verdict=FAIL; fail=1; }; \
		printf '  %-30s bare:%s (want 401)  bearer:%s (want 404, no such query)  %s\n' "/unio/v1/definition/query" "$$no" "$$ok" "$$verdict"; \
		for r in idem $(if $(filter 1,$(BETTER)),idem2); do \
			no=$$(curl -sk -o /dev/null -w '%{http_code}' "https://localhost/$$r/admin/auth/me"); \
			clin=$$(curl -sk -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $$TOKEN" "https://localhost/$$r/admin/auth/me"); \
			[ "$$no" = 401 ] && [ "$$clin" = 401 ] && verdict=OK || { verdict=FAIL; fail=1; }; \
			printf '  %-30s bare:%s (want 401)  freshehr token:%s (want 401)  %s\n' "/$$r/admin/auth/me" "$$no" "$$clin" "$$verdict"; \
		done; \
		for r in unio/ui/ idem/ui/ $(if $(filter 1,$(BETTER)),idem2/ui/); do \
			ui=$$(curl -sk -o /dev/null -w '%{http_code}' "https://localhost/$$r"); \
			[ "$$ui" = 200 ] && verdict=OK || { verdict=FAIL; fail=1; }; \
			printf '  %-30s bare:%s (want 200, login page is client-side)  %s\n' "/$$r" "$$ui" "$$verdict"; \
		done; \
		curl -sk https://localhost/ | grep -q 'href="/unio/ui/"' && verdict=OK || { verdict=FAIL; fail=1; }; \
		printf '  %-30s the front page  %s\n' "/" "$$verdict"; \
		for r in idem/fhir/metadata idem/actuator/health idem2/fhir/metadata idem2/actuator/health unio/actuator/health admin/registry ui/ v1/query/aql better/health better/adminconsole/status better/rest/v1/template; do \
			no=$$(curl -sk -o /dev/null -w '%{http_code}' "https://localhost/$$r"); \
			[ "$$no" = 404 ] && verdict=OK || { verdict=FAIL; fail=1; }; \
			printf '  %-30s bare:%s (want 404, not published)  %s\n' "/$$r" "$$no" "$$verdict"; \
		done; \
	fi; \
	exit $$fail

.PHONY: hades-snomed
hades-snomed: ## Import a local SNOMED CT RF2 zip into hades (SNOMED_ZIP=/path/to/SnomedCT_...zip)
	@# Runs the import in a one-off container against the shared hades-data
	@# volume, entrypoint bypassed (a plain `hades import`, no serve). ~4g heap:
	@# a SNOMED import needs far more than the serving default (-Xmx1g).
	@# MLDS/TRUD auto-download variants are documented in the chart README.
	@test -n "$(SNOMED_ZIP)" || { echo "ERROR: set SNOMED_ZIP=/path/to/SnomedCT_RF2_release.zip"; exit 1; }
	$(COMPOSE) run --rm --no-deps --entrypoint "" \
		-v "$(abspath $(SNOMED_ZIP)):/import/snomed.zip:ro" \
		-e JAVA_OPTS= hades \
		java -Xmx4g -jar /app/hades.jar import /data/snomed.db /import/snomed.zip
	@# serve scans /data/*.db at startup, so a restart picks the new file up.
	$(COMPOSE) restart hades
	@echo "SNOMED imported. Consider raising HADES_JAVA_OPTS to -Xmx2g in docker/.env."

.PHONY: wait
wait: ## Block until every service answers (incl. HAPI, which has no compose healthcheck)
	@bash scripts/wait-healthy.sh

.PHONY: verify
verify: ## Data-plane test suite: templates, mappings, EPS ingest, AQL, tofhir content
	@bash scripts/verify.sh

.PHONY: versions
versions: ## Version drift report: declared pins (compose/Dockerfile/chart) vs running
	@bash scripts/versions.sh

## ── Layer 2: Kubernetes (Helm chart) ─────────────────────────────────────────
## Set ENV=hetzner|dev (default hetzner). Local iteration uses values-dev.

.PHONY: helm-lint
helm-lint: ## Lint the chart (default + each values file)
	helm lint $(CHART)
	@for f in hetzner dev; do echo "── $$f ──"; helm lint $(CHART) -f $(CHART)/values-$$f.yaml; done

.PHONY: helm-render
helm-render: ## Render the chart to stdout (ENV=hetzner|dev)
	helm template health-stack $(CHART) -n $(NS) -f $(CHART)/values-$(ENV).yaml

.PHONY: helm-dev
helm-dev: ## Install the chart on kind/minikube (values-dev; placeholder secrets + openfhir-license required)
	helm upgrade --install health-stack $(CHART) -n $(NS) --create-namespace \
		-f $(CHART)/values-dev.yaml --timeout 15m

.PHONY: helm-install
helm-install: ## Install the chart (ENV=hetzner|dev; needs real Secrets pre-created; set DOMAIN=...)
	helm upgrade --install health-stack $(CHART) -n $(NS) --create-namespace \
		-f $(CHART)/values-$(ENV).yaml --timeout 15m $(if $(DOMAIN),--set ingress.host=$(DOMAIN),)
	@echo "Standalone install: create Secrets from $(CHART)/secrets.example.yaml + the openfhir-license Secret."
	@echo "(Via Terraform on Hetzner they are generated for you — see docs/hetzner.md > Credentials.)"

.PHONY: helm-uninstall
helm-uninstall: ## Uninstall the chart release
	helm uninstall health-stack -n $(NS)

.PHONY: k8s-status
k8s-status: ## Show pods in the health-stack namespace
	kubectl get pods -n $(NS) -o wide

## ── Layer 3: Terraform (per-cloud env) ───────────────────────────────────────
## Hetzner k3s only. Runs in terraform/envs/hetzner.

.PHONY: tf-init
tf-init: ## terraform init
	cd $(TF_ENV) && terraform init

.PHONY: tf-plan
tf-plan: ## terraform plan
	cd $(TF_ENV) && terraform plan

.PHONY: tf-cluster
tf-cluster: ## Phase 1: provision the cluster only (install_apps=false)
	cd $(TF_ENV) && terraform apply -var 'install_apps=false'

.PHONY: tf-apply
tf-apply: ## Phase 2: install add-ons + the health-stack chart (install_apps=true)
	cd $(TF_ENV) && terraform apply

.PHONY: tf-destroy
tf-destroy: ## Tear down all infrastructure
	cd $(TF_ENV) && terraform destroy

.PHONY: tf-fmt
tf-fmt: ## Format all terraform files (shared modules + all envs)
	cd terraform && terraform fmt -recursive

.PHONY: tf-validate
tf-validate: ## Validate the terraform configuration
	cd $(TF_ENV) && terraform validate

## ── Meta ─────────────────────────────────────────────────────────────────────

.PHONY: help
help: ## Show this help
	@grep -E '^[a-zA-Z0-9_-]+:.*?## .*$$' $(MAKEFILE_LIST) \
		| awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-20s\033[0m %s\n", $$1, $$2}'
