# Regular Mac Setup

Public-safe bootstrap scripts for Steven's local Mac web development setup.

The goal is to clone this repo on a new Mac and step through the dependencies
needed to run these local Valet sites:

- `https://webexpo.test`
- `https://readia.test`
- `https://reshape.test`
- `https://picplace.test`

The repo intentionally does not contain credentials, database dumps, API keys,
private `.env` files, production media, or the old `~/Sites/site.sh` password.

## Quick Start

```sh
git clone git@github.com:regularsteven/regular-mac-setup.git ~/Documents/dev/regular-mac-setup
cd ~/Documents/dev/regular-mac-setup
cp config/sites.example.env config/sites.env
$EDITOR config/sites.env
./bin/bootstrap
./bin/check
```

For a staged setup:

```sh
./bin/bootstrap --only deps
./bin/bootstrap --only valet
./bin/bootstrap --only db
./bin/bootstrap --only sites
```

## Before Running

Install Apple's command line tools:

```sh
xcode-select --install
```

Install Homebrew from <https://brew.sh> if it is not already installed.

Configure GitHub SSH access before cloning the private app repos:

```sh
ssh -T git@github.com
```

## What Bootstrap Does

`./bin/bootstrap` is designed to be idempotent:

- installs Homebrew packages from `Brewfile`
- starts local Homebrew services for MySQL, Redis, and Mailpit
- installs Laravel Valet through Composer global packages
- creates local MySQL databases and users
- clones missing app repositories into `~/Sites`
- creates `.env` files from `.env.example` when missing
- writes local URL/database values into each `.env`
- installs Composer and NPM dependencies
- links and secures each site with Valet

Existing project folders and databases are skipped. The script never drops local
data.

## Local Config

`config/sites.env` is ignored by Git. It can contain local passwords and machine
preferences.

Important values:

```sh
SITES_ROOT="$HOME/Sites"
GIT_PROTOCOL=ssh
DB_ROOT_USER=root
DB_ROOT_PASSWORD=
LOCAL_DB_PASSWORD=
RUN_MIGRATIONS=false
RUN_NPM_INSTALL=true
RUN_COMPOSER_INSTALL=true
```

If `LOCAL_DB_PASSWORD` is blank and `config/sites.env` does not exist,
`./bin/bootstrap` generates one.

## Site Sources

The site list is in `config/sites.tsv`.

- `readia`: `git@github.com:regularsteven/readia.git`
- `reshape`: `git@github.com:regularsteven/reshape-server.git`
- `picplace`: `git@github.com:regularsteven/picplace.git`
- `webexpo`: WordPress core plus `git@github.com:regularsteven/webexpo-theme.git`

## Database And Content

Version 1 creates empty local databases only. It does not import production SQL
dumps or media. Keep dumps outside this repo and import them manually when
needed.

Redacted WebExpo migration/deploy script references live in
`docs/reference/webexpo/`.

## Useful Checks

```sh
./bin/check
valet links
mysql -uroot -p -e "SHOW DATABASES;"
```

## Publishing

This repo is safe to publish if `config/sites.env` is not committed.

```sh
git init
git add .
git commit -m "Create Mac web development bootstrap"
gh repo create regularsteven/regular-mac-setup --public --source=. --push
```
