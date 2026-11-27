FROM ruby:4.0.10-slim-bookworm AS base

WORKDIR /app

RUN apt-get update && \
    apt-get install --no-install-recommends -y libpq5 libvips-tools qpdf && \
    rm -rf /var/lib/apt/lists/*

FROM base AS build

ENV BUNDLE_FROZEN=true

RUN apt-get update && \
    apt-get install --no-install-recommends -y build-essential libpq-dev && \
    rm -rf /var/lib/apt/lists/*

COPY .ruby-version Gemfile Gemfile.lock ./
RUN bundle install

FROM base

ENV BUNDLE_FROZEN=true

RUN groupadd --gid 10001 helpdesk && \
    useradd --uid 10001 --gid helpdesk --create-home helpdesk && \
    install -d -o helpdesk -g helpdesk /app/log /app/tmp /app/tmp/pids && \
    install -d -m 0700 -o helpdesk -g helpdesk /app/storage/attachments

COPY --from=build /usr/local/bundle /usr/local/bundle
COPY --chown=helpdesk:helpdesk . .

USER helpdesk
EXPOSE 3000

CMD ["bin/rails", "server", "-b", "0.0.0.0"]
