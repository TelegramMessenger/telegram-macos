#/bin/sh
set -e

export PATH="$PATH:$HOME/.credentials"
source variables.sh
MAIN_REPOSITORY=$PWD
cd ..
if [ -n "${TELEGRAM_DEPLOY_BRANCH:-}" ]; then
    deploy_directory="${TELEGRAM_DEPLOY_DIR:?TELEGRAM_DEPLOY_DIR is required for a deploy branch override}"
    if [ ! -d "$deploy_directory" ]; then
        git clone --branch "$TELEGRAM_DEPLOY_BRANCH" "$deploy_repository" "$deploy_directory"
    fi
    cd "$deploy_directory"
    git reset --hard
    git fetch origin "$TELEGRAM_DEPLOY_BRANCH"
    git checkout --detach FETCH_HEAD
    exit 0
fi
if [ ! -d "./deploy" ]; then
    mkdir -p ./deploy
    git clone "$deploy_repository" deploy
else
    cd ./deploy
    git reset --hard
    git pull origin master
    cd ..
fi
