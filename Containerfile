# lab-runner image: every lab plus every tool needed to run them.
# Build:  just image   (or: podman build -t localhost/ocp-network-demos:dev -f Containerfile .)
#
# Run from a laptop with a scoped token (no kubeconfig needed):
#   podman run --rm -it -e OND_API=https://api.cluster.example.com:6443 \
#     -e OND_TOKEN_FILE=/run/secrets/token -v ./lab-runner.token:/run/secrets/token:ro,Z \
#     localhost/ocp-network-demos:dev
#
# Pin UBI_IMAGE to a digest for releases.
ARG UBI_IMAGE=registry.access.redhat.com/ubi9/ubi-minimal:latest
FROM ${UBI_IMAGE}

ARG TARGETARCH=amd64
ARG OCP_CHANNEL=stable-4.22
ARG YQ_VERSION=v4.44.3
ARG GUM_VERSION=0.14.5
ARG JUST_VERSION=1.36.0

RUN microdnf install -y --nodocs tar gzip findutils which less && microdnf clean all

RUN set -eux; \
    case "${TARGETARCH}" in \
      amd64) OC_SUFFIX=""; YQ_ARCH=amd64; GUM_ARCH=x86_64; JUST_ARCH=x86_64 ;; \
      arm64) OC_SUFFIX="-arm64"; YQ_ARCH=arm64; GUM_ARCH=arm64; JUST_ARCH=aarch64 ;; \
      *) echo "unsupported arch ${TARGETARCH}"; exit 1 ;; \
    esac; \
    curl -fsSL "https://mirror.openshift.com/pub/openshift-v4/clients/ocp/${OCP_CHANNEL}/openshift-client-linux${OC_SUFFIX}.tar.gz" \
      | tar -xz -C /usr/local/bin oc kubectl; \
    curl -fsSL -o /usr/local/bin/yq "https://github.com/mikefarah/yq/releases/download/${YQ_VERSION}/yq_linux_${YQ_ARCH}"; \
    chmod +x /usr/local/bin/yq; \
    curl -fsSL "https://github.com/charmbracelet/gum/releases/download/v${GUM_VERSION}/gum_${GUM_VERSION}_Linux_${GUM_ARCH}.tar.gz" \
      | tar -xz -C /tmp; \
    find /tmp -name gum -type f -exec mv {} /usr/local/bin/gum \; ; \
    curl -fsSL "https://github.com/casey/just/releases/download/${JUST_VERSION}/just-${JUST_VERSION}-${JUST_ARCH}-unknown-linux-musl.tar.gz" \
      | tar -xz -C /usr/local/bin just; \
    rm -rf /tmp/*

ENV OND_ROOT=/opt/ocp-network-demos \
    HOME=/tmp \
    PATH=/opt/ocp-network-demos/bin:${PATH}

# Only what the runner needs. envs/ keeps just the documentation example;
# real profiles are mounted at run time (-v ./envs/local.env:/opt/ocp-network-demos/envs/local.env:ro,Z).
COPY bin/ ${OND_ROOT}/bin/
COPY lib/ ${OND_ROOT}/lib/
COPY labs/ ${OND_ROOT}/labs/
COPY bootstrap/ ${OND_ROOT}/bootstrap/
COPY components/ ${OND_ROOT}/components/
COPY envs/example.env envs/README.md ${OND_ROOT}/envs/
COPY justfile README.md ${OND_ROOT}/

WORKDIR ${OND_ROOT}
USER 1001
ENTRYPOINT ["/opt/ocp-network-demos/bin/labs"]
CMD ["menu"]
