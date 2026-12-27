# For run.sh: Dart with the library that moves the date.
FROM dart:3.13.7@sha256:ca3ef5fe9194012074a24b03515b2c5b58dd7d4ae8c87bf463d61b5d0647f426
RUN apt-get update -qq && apt-get install -y -qq gcc libc6-dev openssl tzdata >/dev/null
COPY shift.c /shift.c
RUN gcc -shared -fPIC -O1 -o /shift.so /shift.c
