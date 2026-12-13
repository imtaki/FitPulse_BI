# Source from the repository root in the terminal used for recording.
case "${1:-recording}" in
  recording)
    export COMPOSE_PROJECT_NAME=fitpulse_recording POSTGRES_PORT=25432 MONGO_PORT=37027 GRAFANA_PORT=23000
    export FITPULSE_SOURCE_DIR="$PWD/data/full/demo"
    ;;
  fixture)
    export COMPOSE_PROJECT_NAME=fitpulse_showcase POSTGRES_PORT=15432 MONGO_PORT=27027 GRAFANA_PORT=13000
    unset FITPULSE_SOURCE_DIR
    ;;
  *) echo 'Use: source scripts/showcase-env.sh recording|fixture' >&2; return 2 ;;
esac
export FITPULSE_DB_BACKEND=compose
export WEKA_CLASSPATH="$PWD/ml/target/dependency/*"
if [ -d /Library/Java/JavaVirtualMachines/temurin-21.jdk/Contents/Home ]; then
  export PENTAHO_JAVA_HOME=/Library/Java/JavaVirtualMachines/temurin-21.jdk/Contents/Home
fi
