# AWS Emulator image used to run the IntegrationTests locally.
# AWS publishes the emulator as RPM and Debian packages only, no container image.
FROM public.ecr.aws/amazonlinux/amazonlinux:2023-minimal

# version.env holds the emulator version and the SHA-256 of each package
COPY version.env /tmp/version.env

RUN . /tmp/version.env \
    && ARCH="$(uname -m)" \
    && EXPECTED="$(eval echo "\$RPM_SHA256_$(echo "$ARCH" | tr 'a-z' 'A-Z')")" \
    && curl -fsSLo /tmp/aws-emulator.rpm \
       "https://downloads.aws.com/aws-emulator/packages/aws-emulator/LTS/aws-emulator-${EMULATOR_VERSION}-1-${ARCH}.rpm" \
    && echo "${EXPECTED}  /tmp/aws-emulator.rpm" | sha256sum --check - \
    && rpm -i /tmp/aws-emulator.rpm \
    && rm /tmp/aws-emulator.rpm /tmp/version.env \
    && mkdir -p /home/emulator/.aws/emulator \
    && chown -R 1000 /home/emulator

USER 1000
ENV HOME=/home/emulator EMULATOR_BIND_ADDRESS=0.0.0.0
ENTRYPOINT ["aws-emulator"]
