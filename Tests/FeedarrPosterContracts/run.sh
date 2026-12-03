#!/bin/zsh
set -eu
cd "${0:A:h}/../.."
poster_test_dir=$(mktemp -d /tmp/feedarr-poster-contracts.XXXXXX)
trap 'rm -rf "$poster_test_dir"' EXIT
poster_source_dir=feedarr-ios/feedarr-ios
swiftc -disable-sandbox -swift-version 5 -default-isolation MainActor -module-cache-path "$poster_test_dir/cache" -o "$poster_test_dir/contracts" \
  Tests/FeedarrPosterContracts/Stubs.swift Tests/FeedarrPosterContracts/Contracts.swift \
  "$poster_source_dir/Services/Feedarr/FeedarrHTTPClient.swift" \
  "$poster_source_dir/Services/Feedarr/FeedarrServerURL.swift" \
  "$poster_source_dir/Services/Feedarr/FeedarrCredentialsStore.swift" \
  "$poster_source_dir/Services/Feedarr/FeedarrTorrentService.swift" \
  "$poster_source_dir/Services/Feedarr/FeedarrActivityStore.swift" \
  "$poster_source_dir/Views/Feedarr/FeedarrTorrentExportSheet.swift" \
  "$poster_source_dir/Services/Feedarr/FeedarrAPIClient.swift" \
  "$poster_source_dir/Views/Feedarr/FeedarrManualPosterModel.swift" \
  "$poster_source_dir/Views/Feedarr/FeedarrReleasesModel.swift" \
  "$poster_source_dir/Views/Feedarr/FeedarrStatsModel.swift" \
  "$poster_source_dir/Models/Feedarr/FeedarrTracker.swift" \
  "$poster_source_dir/Models/Feedarr/FeedarrSource.swift" \
  "$poster_source_dir/Models/Feedarr/FeedarrRelease.swift" \
  "$poster_source_dir/Models/Feedarr/FeedarrReleasesResponse.swift" \
  "$poster_source_dir/Models/Feedarr/FeedarrTopResponse.swift" \
  "$poster_source_dir/Models/Feedarr/FeedarrSort.swift" \
  "$poster_source_dir/Models/Feedarr/FeedarrCategory.swift" \
  "$poster_source_dir/Models/Feedarr/FeedarrStats.swift" \
  "$poster_source_dir/Models/Feedarr/FeedarrManualPoster.swift"
"$poster_test_dir/contracts"
