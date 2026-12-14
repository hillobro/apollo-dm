#!/usr/bin/env bash
set -euo pipefail

# Build and assemble a standalone Dameng DM8 release package for Apollo 2.4.0.
#
# Output:
#   dist/apollo-dm-2.4.0/
#   dist/apollo-dm-2.4.0.tar.gz
#
# Environment overrides:
#   JAVA_HOME        Path to JDK 8 (recommended)
#   MVN_OPTS         Extra Maven options (e.g. "-s custom-settings.xml")

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
VERSION="2.4.0"
DIST_NAME="apollo-dm-${VERSION}"
DIST_DIR="${ROOT_DIR}/dist/${DIST_NAME}"

cd "$ROOT_DIR"

if [[ -n "${JAVA_HOME:-}" && -x "${JAVA_HOME}/bin/java" ]]; then
  export PATH="${JAVA_HOME}/bin:${PATH}"
fi

echo "=== [1/3] Building apollo-configservice and apollo-adminservice (profile: dm) ==="
mvn ${MVN_OPTS:-} clean package -DskipTests \
  -pl apollo-configservice,apollo-adminservice -am \
  -Dapollo_profile=dm \
  -Dspring_datasource_url="jdbc:dm://127.0.0.1:5236?SCHEMA=ApolloConfigDB" \
  -Dspring_datasource_username="YOUR_DB_USER" \
  -Dspring_datasource_password=""

echo "=== [2/3] Building apollo-portal (profile: auth,dm) ==="
mvn ${MVN_OPTS:-} clean package -DskipTests \
  -pl apollo-portal -am \
  -Dapollo_profile=auth,dm \
  -Dspring_datasource_url="jdbc:dm://127.0.0.1:5236?SCHEMA=ApolloPortalDB" \
  -Dspring_datasource_username="YOUR_DB_USER" \
  -Dspring_datasource_password="" \
  -Ddev_meta="http://127.0.0.1:8080" \
  -Dfat_meta="http://127.0.0.1:8080" \
  -Duat_meta="http://127.0.0.1:8080" \
  -Dpro_meta="http://127.0.0.1:8080"

echo "=== [3/3] Assembling release package: ${DIST_DIR} ==="
rm -rf "${DIST_DIR}" "${ROOT_DIR}/dist/${DIST_NAME}.tar.gz"
mkdir -p "${DIST_DIR}/sql" \
         "${DIST_DIR}/scripts" \
         "${DIST_DIR}/configservice/config" \
         "${DIST_DIR}/adminservice/config" \
         "${DIST_DIR}/portal/config"

cp "${ROOT_DIR}/apollo-configservice/target/apollo-configservice-${VERSION}.jar" "${DIST_DIR}/configservice/"
cp "${ROOT_DIR}/apollo-adminservice/target/apollo-adminservice-${VERSION}.jar" "${DIST_DIR}/adminservice/"
cp "${ROOT_DIR}/apollo-portal/target/apollo-portal-${VERSION}.jar" "${DIST_DIR}/portal/"

cp "${ROOT_DIR}/scripts/dm/conf/configservice/application.properties" "${DIST_DIR}/configservice/config/"
cp "${ROOT_DIR}/scripts/dm/conf/adminservice/application.properties" "${DIST_DIR}/adminservice/config/"
cp "${ROOT_DIR}/scripts/dm/conf/portal/application.properties" "${DIST_DIR}/portal/config/"
cp "${ROOT_DIR}/scripts/dm/conf/portal/apollo-env.properties" "${DIST_DIR}/portal/config/"

cp "${ROOT_DIR}/scripts/sql/dm/apolloconfigdb.sql" "${DIST_DIR}/sql/"
cp "${ROOT_DIR}/scripts/sql/dm/apolloportaldb.sql" "${DIST_DIR}/sql/"

cp "${ROOT_DIR}/scripts/dm/start.sh" "${ROOT_DIR}/scripts/dm/stop.sh" "${DIST_DIR}/scripts/"
chmod +x "${DIST_DIR}/scripts/start.sh" "${DIST_DIR}/scripts/stop.sh"

cp "${ROOT_DIR}/README-DM.md" "${DIST_DIR}/README.md"

(
  cd "${ROOT_DIR}/dist"
  tar -czf "${DIST_NAME}.tar.gz" "${DIST_NAME}"
)

echo "=== Build complete ==="
ls -lh "${ROOT_DIR}/dist/${DIST_NAME}.tar.gz" \
       "${DIST_DIR}/configservice/apollo-configservice-${VERSION}.jar" \
       "${DIST_DIR}/adminservice/apollo-adminservice-${VERSION}.jar" \
       "${DIST_DIR}/portal/apollo-portal-${VERSION}.jar"
