#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  scripts/bootstrap-github-tracker.sh [--repo OWNER/REPO] [--dry-run]
  scripts/bootstrap-github-tracker.sh OWNER/REPO

Bootstraps the GitHub tracker for a repository by creating:
  - section labels
  - phase milestones
  - starter issues

If no repository is provided, the script uses the current GitHub repository.
EOF
}

REPO=""
DRY_RUN=0

while (($# > 0)); do
  case "$1" in
    --repo)
      REPO="${2:?missing value for --repo}"
      shift 2
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      if [[ -z "$REPO" ]]; then
        REPO="$1"
        shift
      else
        printf 'Unexpected argument: %s\n' "$1" >&2
        usage >&2
        exit 1
      fi
      ;;
  esac
done

require_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    printf 'Missing required command: %s\n' "$1" >&2
    exit 1
  fi
}

log() {
  printf '%s\n' "$*" >&2
}

run() {
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf '[dry-run]' >&2
    printf ' %q' "$@" >&2
    printf '\n' >&2
    return 0
  fi

  "$@"
}

append_cache_line() {
  local cache_name="$1"
  local value="$2"
  local current

  current="${!cache_name:-}"
  if [[ -z "$current" ]]; then
    printf -v "$cache_name" '%s' "$value"
  else
    printf -v "$cache_name" '%s\n%s' "$current" "$value"
  fi
}

cache_contains_line() {
  local cache_value="$1"
  local expected="$2"

  grep -Fqx "$expected" <<<"$cache_value"
}

issue_number_by_title() {
  local title="$1"

  awk -F $'\t' -v target="$title" '$2 == target { print $1; exit }' <<<"$ISSUES_CACHE"
}

issue_body() {
  local section="$1"
  local criteria="$2"

  cat <<EOF
Section: $section

Status: Not started
Owner: Unassigned
Target date: TBD
Evidence / links: TBD

Completion criteria:
- $criteria
EOF
}

ensure_label() {
  local name="$1"
  local color="$2"
  local description="$3"

  if cache_contains_line "$LABELS_CACHE" "$name"; then
    log "Ensuring label: $name"
    run gh label edit "$name" --repo "$REPO" --color "$color" --description "$description" >/dev/null
    return
  fi

  log "Creating label: $name"
  run gh label create "$name" --repo "$REPO" --color "$color" --description "$description" >/dev/null
  append_cache_line LABELS_CACHE "$name"
}

ensure_milestone() {
  local title="$1"
  local description="$2"

  if cache_contains_line "$MILESTONES_CACHE" "$title"; then
    log "Milestone exists: $title"
    return
  fi

  log "Creating milestone: $title"
  run gh api "repos/$REPO/milestones" --method POST -f title="$title" -f description="$description" >/dev/null
  append_cache_line MILESTONES_CACHE "$title"
}

ensure_issue() {
  local milestone="$1"
  local section="$2"
  local title="$3"
  local criteria="$4"
  local number
  local body

  number="$(issue_number_by_title "$title")"
  body="$(issue_body "$section" "$criteria")"

  if [[ -n "$number" ]]; then
    log "Updating issue #$number: $title"
    run gh issue edit "$number" \
      --repo "$REPO" \
      --title "$title" \
      --body "$body" \
      --milestone "$milestone" \
      --add-label "$section" >/dev/null
    return
  fi

  log "Creating issue: $title"
  run gh issue create \
    --repo "$REPO" \
    --title "$title" \
    --body "$body" \
    --milestone "$milestone" \
    --label "$section" >/dev/null
}

require_command gh
gh auth status >/dev/null

if [[ -z "$REPO" ]]; then
  REPO="$(gh repo view --json nameWithOwner --jq '.nameWithOwner')"
fi

LABELS_CACHE="$(gh api "repos/$REPO/labels?per_page=100" --paginate --jq '.[].name' 2>/dev/null || true)"
MILESTONES_CACHE="$(gh api "repos/$REPO/milestones?state=all&per_page=100" --paginate --jq '.[].title' 2>/dev/null || true)"
ISSUES_CACHE="$(gh issue list --repo "$REPO" --state all --limit 200 --json number,title --jq '.[] | [.number, .title] | @tsv' 2>/dev/null || true)"

LABELS_DATA=$(cat <<'EOF'
Cross-Cutting|1D76DB|Cross-cutting work items
Data Analysis|0E8A16|Data analysis work items
Data Ingest|FBCA04|Data ingest work items
Data Submission|D93F0B|Data submission work items
Interpretation & Reporting|5319E7|Interpretation and reporting work items
EOF
)

MILESTONES_DATA=$(cat <<'EOF'
Phase 0: Governance & Operations|Define governance, prioritization, resilience, monitoring, and metadata controls before operational setup begins.
Phase 1: Setup & Validation|Establish the computational environment, reproducibility controls, and baseline validation for the analysis pipeline.
Phase 2: Operational Readiness|Prepare the workflow, SOPs, submission process, and reporting templates needed for routine operations.
Phase 3: Pre-Season Implementation|Implement pre-season QC, version tracking, schedule definition, metadata linkage, and reporting procedures.
Phase 4: During Season|Run the production submission and reporting workflow during the active season.
Phase 5: Post-Season|Complete post-season reporting and evaluate overall pipeline performance.
EOF
)

ISSUES_DATA=$(cat <<'EOF'
Phase 0: Governance & Operations|Cross-Cutting|Define turnaround time targets for analysis and reporting|Document turnaround targets (for example sample-to-report time) and track them.
Phase 0: Governance & Operations|Data Ingest|Define sample prioritization criteria|Document prioritization rules and apply them during processing.
Phase 0: Governance & Operations|Cross-Cutting|Define contingency plans for pipeline/infrastructure failure|Document failure procedures and include evidence of testing.
Phase 0: Governance & Operations|Data Analysis|Implement continuous monitoring metrics|Track metrics such as QC pass rate, turnaround time, and success rate.
Phase 0: Governance & Operations|Cross-Cutting|Define metadata standards and change management for pipelines|Enforce a metadata schema and track pipeline updates/versioning.
Phase 1: Setup & Validation|Cross-Cutting|Define computational infrastructure|Commit infrastructure documentation in the repository.
Phase 1: Setup & Validation|Cross-Cutting|Implement reproducible environments|Keep environment files in the repository and make them runnable.
Phase 1: Setup & Validation|Cross-Cutting|Establish version control|Maintain a repository with workflows in place.
Phase 1: Setup & Validation|Data Analysis|Configure computational environment|Install required tools and verify they work.
Phase 1: Setup & Validation|Data Analysis|Validate analysis pipeline|Commit a validation report.
Phase 2: Operational Readiness|Data Ingest|Identify sequence data sources|Document sequence data sources in the repository.
Phase 2: Operational Readiness|Data Ingest|Define acceptance/rejection criteria|Document and use acceptance/rejection criteria.
Phase 2: Operational Readiness|Data Ingest|Establish target sample throughput and define reporting period|Define minimum and expected samples per week or month and the reporting cadence.
Phase 2: Operational Readiness|Data Analysis|Develop SOPs|Commit SOPs in the repository.
Phase 2: Operational Readiness|Data Analysis|Implement automated workflows|Make the pipeline runnable with minimal manual steps.
Phase 2: Operational Readiness|Data Submission|Develop submission SOPs|Commit submission SOPs in the repository.
Phase 2: Operational Readiness|Interpretation & Reporting|Define report templates|Commit Quarto templates in the repository.
Phase 3: Pre-Season Implementation|Data Ingest|Implement QC checks|Generate QC logs.
Phase 3: Pre-Season Implementation|Data Analysis|Track pipeline versions|Track versioning in the repository.
Phase 3: Pre-Season Implementation|Data Submission|Define submission schedule|Document the submission schedule.
Phase 3: Pre-Season Implementation|Interpretation & Reporting|Link sequence to metadata|Produce an integrated dataset.
Phase 3: Pre-Season Implementation|Interpretation & Reporting|Develop reporting SOPs|Commit reporting SOPs.
Phase 4: During Season|Data Submission|Productionalize submission workflow|Run regular submissions.
Phase 4: During Season|Interpretation & Reporting|Generate mid-season report|Commit the mid-season report in the repository.
Phase 4: During Season|Interpretation & Reporting|Disseminate reports|Maintain evidence of report distribution.
Phase 5: Post-Season|Interpretation & Reporting|Generate post-season report|Commit the post-season report in the repository.
Phase 5: Post-Season|Cross-Cutting|Evaluate pipeline performance|Document the evaluation.
EOF
)

log "Bootstrapping tracker in $REPO"

while IFS='|' read -r name color description; do
  [[ -n "$name" ]] || continue
  ensure_label "$name" "$color" "$description"
done <<<"$LABELS_DATA"

while IFS='|' read -r title description; do
  [[ -n "$title" ]] || continue
  ensure_milestone "$title" "$description"
done <<<"$MILESTONES_DATA"

while IFS='|' read -r milestone section title criteria; do
  [[ -n "$title" ]] || continue
  ensure_issue "$milestone" "$section" "$title" "$criteria"
done <<<"$ISSUES_DATA"

log "Tracker bootstrap complete for $REPO"
