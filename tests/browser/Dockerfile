# Playwright with its browsers, plus the test package locked in package-lock.json.
ARG PLAYWRIGHT_IMAGE
FROM ${PLAYWRIGHT_IMAGE}
WORKDIR /tests
COPY package.json package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY playwright.config.mjs *.spec.mjs ./
ENTRYPOINT ["npx", "playwright", "test"]
