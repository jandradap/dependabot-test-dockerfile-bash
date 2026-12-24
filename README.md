# dependabot-test-dockerfile-bash

Proyecto de ejemplo diseñado para probar **GitHub Dependabot** junto con una aplicación sencilla en **Bash**, empaquetada sobre imágenes oficiales del **Red Hat Container Catalog (UBI 9 Minimal)** y preparada para ejecutarse en **Red Hat OpenShift** siguiendo las mejores prácticas de seguridad y CI/CD.

## Estructura del proyecto

```text
.
├── .github/
│   ├── dependabot.yml          # Análisis automático de Docker y GitHub Actions
│   └── workflows/
│       └── ci-cd.yml           # Pipeline completo: lint, tests, build, smoke test OpenShift, Trivy, GHCR y SLSA
├── openshift/
│   └── deployment.yaml         # Manifiesto Deployment compatible con SCC restricted-v2
├── src/
│   └── app.sh                  # Aplicación Bash con logs JSON, healthcheck y apagado limpio (SIGTERM)
├── tests/
│   └── test_app.sh             # Suite de pruebas automatizadas en Bash
├── .dockerignore
├── .hadolint.yaml              # Reglas de Hadolint restringidas al catálogo de Red Hat
├── Dockerfile                  # Imagen UBI 9 Minimal compatible con UID arbitrario de OpenShift
└── README.md
```

## Mejores prácticas implementadas

### 1. Aplicación Bash (`src/app.sh`)
- Modo estricto (`set -Eeuo pipefail` e `IFS=$'\n\t'`).
- Logs estructurados en **JSON** hacia `stdout` (INFO/DEBUG) y `stderr` (WARN/ERROR) con timestamp UTC ISO-8601, `uid` y `gid`.
- Manejo limpio de señales `SIGTERM` y `SIGINT` para apagado ordenado en Kubernetes/OpenShift (exit code `0`).
- Comprobación de salud (`--healthcheck`) basada en heartbeat en `/tmp/app.healthy`, compatible con `readOnlyRootFilesystem: true`.
- Modo `--once` útil para pruebas rápidas y `CronJob`s.

### 2. Contenedor Red Hat UBI 9 para OpenShift (`Dockerfile`)
- Imagen base oficial del catálogo de Red Hat: `registry.access.redhat.com/ubi9/ubi-minimal` fijada con tag minor + digest SHA-256 inmutable (`@sha256:...`).
- Compatible con la SCC **`restricted-v2`** de OpenShift:
  - Permisos de grupo `0` (`chgrp -R 0` y `chmod -R g=u`) para funcionar con cualquier UID aleatorio asignado por OpenShift.
  - Usuario numérico no-root (`USER 1001`) para superar `runAsNonRoot: true`.
  - Compatible con sistema de archivos raíz de solo lectura (`readOnlyRootFilesystem: true`) escribiendo el estado efímero en `/tmp`.
  - `ENTRYPOINT` en formato exec (`["/opt/app/app.sh"]`) para que PID 1 reciba `SIGTERM` directamente.
- Etiquetas estándar OCI y metadatos recomendados por Red Hat/OpenShift (`io.k8s.*`, `io.openshift.tags`, `name`, `summary`, etc.).
- `.hadolint.yaml` restringe `trustedRegistries` exclusivamente a `registry.access.redhat.com` y `registry.redhat.io`.

### 3. Pipeline de GitHub Actions (`.github/workflows/ci-cd.yml`)
- **Mínimo privilegio**: `permissions` restrictivos a nivel de workflow y elevados por job solo cuando hace falta.
- **Pinning por SHA**: todas las GitHub Actions fijadas a commit SHA completo de 40 caracteres (compatible con actualizaciones automáticas de Dependabot).
- **Concurrency & timeouts**: cancelación de ejecuciones obsoletas en PRs y `timeout-minutes` en todos los jobs.
- **Linting**: `bash -n`, `ShellCheck` (`--severity=style`) y `Hadolint`.
- **Tests unitarios**: ejecución automática de `tests/test_app.sh`.
- **Smoke test simulando OpenShift `restricted-v2`**: ejecuta el contenedor con `--user 1000680000:0 --read-only --tmpfs /tmp --cap-drop=ALL --security-opt=no-new-privileges`, valida `--healthcheck` y verifica salida `0` tras `SIGTERM`.
- **Seguridad con Trivy**: escaneo de vulnerabilidades de imagen (con reporte SARIF en la pestaña *Security* y fallo en `CRITICAL`/`HIGH` corregibles) + escaneo de configuración IaC de `Dockerfile` y `openshift/deployment.yaml`.
- **Publicación y cadena de suministro**: imagen multi-arquitectura (`linux/amd64`, `linux/arm64`) en **GHCR**, con **SBOM** SPDX, **provenance** BuildKit y **SLSA Build Provenance Attestation** nativa de GitHub (`actions/attest-build-provenance`).
- **Re-escaneo semanal** por `schedule` (cron) para detectar nuevos CVEs incluso sin cambios de código.

### 4. Configuración de Dependabot (`.github/dependabot.yml`)
- Analiza dos ecosistemas:
  1. **`docker`**: revisa la imagen base de Red Hat (`registry.access.redhat.com/ubi9/ubi-minimal`) actualizando tanto el tag como el digest `@sha256:...`, e ignorando saltos automáticos de versión mayor (p. ej. UBI 9 → UBI 10).
  2. **`github-actions`**: actualiza las Actions fijadas por SHA en `.github/workflows/`, agrupando actualizaciones `minor` y `patch` en un único PR y manteniendo las `major` separadas.

> **Nota para pruebas inmediatas con Dependabot:**
> Para que puedas verificar el funcionamiento de Dependabot nada más subir el repositorio a GitHub, la imagen base está fijada deliberadamente a `ubi9/ubi-minimal:9.8` (estando disponible `9.9`) y varias GitHub Actions están una versión `patch`/`minor` por detrás de la última publicada. De este modo, al activar o lanzar Dependabot se abrirán PRs reales inmediatamente.

## Cómo probarlo en local

### Ejecutar tests en Bash
```bash
bash tests/test_app.sh
```

### Construir y probar con Podman (o Docker) simulando OpenShift
```bash
podman build -t dependabot-bash-demo:local .

# Simular OpenShift restricted-v2 SCC (UID arbitrario + GID 0 + rootfs solo lectura)
# Nota: en Podman rootless usa un UID dentro de tu /etc/subuid (p. ej. 10068);
# en Docker rootful o OpenShift puede ser cualquier UID alto (p. ej. 1000680000).
podman run --rm \
  --user 10068:0 \
  --read-only \
  --tmpfs /tmp:rw,noexec,nosuid,size=16m \
  --cap-drop=ALL \
  --security-opt=no-new-privileges \
  dependabot-bash-demo:local --once
```

## Cómo probar Dependabot en GitHub

1. Sube los cambios a la rama `main`:
   ```bash
   git add .
   git commit -m "feat: add OpenShift Bash app, UBI9 Dockerfile, CI/CD workflow and Dependabot"
   git push origin main
   ```
2. En tu repositorio de GitHub ve a **Settings → Advanced Security** (o **Code security**) y asegúrate de tener activados:
   - **Dependency graph**
   - **Dependabot alerts**
   - **Dependabot version updates**
3. Para forzar un análisis inmediato sin esperar al lunes:
   - Ve a **Insights → Dependency graph → Dependabot**.
   - Haz clic en **Check for updates** tanto en `Dockerfile` como en `.github/workflows`.
4. Comprueba que Dependabot abre PRs actualizando:
   - `registry.access.redhat.com/ubi9/ubi-minimal` (tag + `@sha256:...`).
   - Las GitHub Actions de `.github/workflows/ci-cd.yml` manteniendo el formato `@<sha> # vX.Y.Z`.
5. Verifica que cada PR de Dependabot dispara automáticamente el workflow de CI (lint, tests, smoke test OpenShift y Trivy).

## Despliegue en OpenShift

```bash
oc apply -f openshift/deployment.yaml
oc rollout status deployment/dependabot-bash-demo
oc logs -l app.kubernetes.io/name=dependabot-bash-demo
```
