set -e
cd "$(dirname "$0")/.."
exec python3 -B ./tools/l10n gen "$@"
