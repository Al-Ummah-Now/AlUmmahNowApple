# Attaches the reader to every launch of the app; writes what each saw.
mkdir -p "$RUNNER_TEMP/read"
while true; do
  for pid in $(pgrep -f -- "-AUNSampleVideos"); do
    [ -e "$RUNNER_TEMP/read/$pid" ] || { touch "$RUNNER_TEMP/read/$pid"; "$RUNNER_TEMP/reader" "$pid" "$RUNNER_TEMP/read/$pid" & }
  done
  sleep 0.2
done
