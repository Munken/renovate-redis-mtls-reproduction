FROM ghcr.io/renovatebot/base-image:14.2.0@sha256:9b6e3c711ae1b245a4687a081f0a9fe86e4584dde2d342f2128d3b5d93904606

USER root

RUN install-tool node 26.13.1 && install-tool pnpm 11.28.13

ARG RENOVATE_REF=cb9f24f047cd3a1eaea291bb97a03d8105ee4366
WORKDIR /opt/renovate

RUN git init && \
    git remote add origin https://github.com/Munken/renovate.git && \
    git fetch --depth=1 origin "$RENOVATE_REF" && \
    git checkout --detach FETCH_HEAD

ENV CI=true HUSKY=0
RUN pnpm install --frozen-lockfile

COPY fixture/ /workspace/
RUN git -C /workspace init && \
    git -C /workspace add package.json && \
    git -C /workspace -c user.name=Reproduction \
      -c user.email=reproduction@example.invalid \
      -c commit.gpgsign=false commit --no-gpg-sign -m "Add dependency fixture" && \
    chown -R 12021:12021 /workspace

WORKDIR /workspace
USER 12021:12021

# Bound failures, including node-redis's automatic connection retries.
ENTRYPOINT ["timeout", "300", "node", "/opt/renovate/lib/renovate.ts"]
