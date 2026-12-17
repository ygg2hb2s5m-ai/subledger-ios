#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/orbidue-tests.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
compiler=${SWIFTC:-swiftc}
flags=(-swift-version 5 -whole-module-optimization)
if [[ $(uname) == Linux ]]; then flags+=(-use-ld=bfd); fi
sources=(SubLedger/{LedgerLocalization,Models,LedgerActions,LedgerData,LedgerExchange,CustomSchedule,ReminderStages,SubscriptionAdvice,ServiceCatalog,SubscriptionAdvisor,LedgerBatch,LedgerCloud,OrbitDigest,WidgetProjection,CalendarActivity,AnnualReview,FutureSimulator,FamilySplit,LedgerCommand,MotionPhysics}.swift)
"$compiler" "${flags[@]}" -D LEDGER_INTEGRATION "${sources[@]}" \
  SubLedger/{OrbitDissolve,OrbitEntrance,OrbitScene,OrbitWeather,CoverMaterial}.swift \
  tests/{Core,Service,Cloud,Advisor,Rate,Cycle,Reminder,Integration,Annual,Family,Motion,Future,CalendarActivity,Command,Cover}Tests.swift -o "$scratch/ledger"
"$scratch/ledger"
if [[ $(uname) == Darwin ]]; then
  "$compiler" "${flags[@]}" "${sources[@]}" SubLedger/LedgerBackupEncryption.swift \
    tests/BackupEncryptionTests.swift -o "$scratch/crypto"
  "$scratch/crypto"
fi
