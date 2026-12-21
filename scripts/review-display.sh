# Mac frames, App Store and review, at the window's native 2x. GitHub's hosted runner has one 1x display (1024x768, 1x
# modes up to 1920x1080, none HiDPI), so a HiDPI virtual display (scripts/virtual-display.m) becomes the main one and
# the windows open there. If the runner refuses it, the display goes to 1920x1080 so the windows keep their full size at
# 1x. The runner's own 1024x768 cannot hold them: the store's watch window is 881 points tall and opened 677 tall
# (release v0.1.15). Never fails the run unless the caller says "required". Review frames are cropped to the window with
# no upscaling; store frames go on the 2880x1800 canvas (scripts/file-screenshots.py).
virtual_display_pid=""
stop_virtual_display() { [[ -z "$virtual_display_pid" ]] || kill "$virtual_display_pid" 2>/dev/null || true; }

hidpi_display() {
  local requirement="${1:-optional}"
  [[ "$requirement" == required || "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] || return 0
  if ! command -v displayplacer >/dev/null && ! brew install -q displayplacer; then
    [[ "$requirement" == optional ]]
    return
  fi
  local list phys vid="" big tool="build/virtual-display" ids="build/virtual-display.id"
  list=$(displayplacer list 2>&1 || true)
  printf '%s\n' "$list" | grep -E "Persistent screen id|Contextual screen id|Resolution:|Scaling" | head -12 || true
  phys=$(printf '%s\n' "$list" | awk '/Contextual screen id:/ {print $4; exit}' || true)
  mkdir -p build
  if clang -fobjc-arc -framework Foundation -framework CoreGraphics scripts/virtual-display.m -o "$tool" 2>&1; then
    "$tool" >"$ids" 2>&1 &
    virtual_display_pid=$!
    sleep 3
    vid=$(head -1 "$ids" | grep -E '^[0-9]+$' || true)
  fi
  # displayplacer needs a mode for every screen it is given: the physical one keeps its current mode, the virtual one
  # takes its 1440x1100 HiDPI mode (scaling:on), as displayplacer itself lists them once the display exists.
  local vmode="" pmode="" after
  if [[ -n "$vid" && -n "$phys" ]]; then
    after=$(displayplacer list 2>&1 || true)
    printf '%s\n' "$after" | awk -v id="$vid" '/Contextual screen id:/ {on = ($4 == id)} on && /mode [0-9]+:/' | head -8 || true
    vmode=$(printf '%s\n' "$after" | awk -v id="$vid" '/Contextual screen id:/ {on = ($4 == id)}
      on && /mode [0-9]+: res:1440x1100 .*scaling:on/ {sub(/:$/, "", $2); print $2; exit}' || true)
    pmode=$(printf '%s\n' "$after" | awk -v id="$phys" '/Contextual screen id:/ {on = ($4 == id)}
      on && /current mode/ {sub(/:$/, "", $2); print $2; exit}' || true)
  fi
  if [[ -n "$vmode" && -n "$pmode" ]] &&
    displayplacer "id:$vid mode:$vmode origin:(0,0) degree:0" "id:$phys mode:$pmode origin:(1440,0) degree:0"; then
    sleep 3
    echo "virtual HiDPI display $vid is the main display"
  else
    echo "virtual display: ${vid:-$(head -2 "$ids" 2>/dev/null | xargs || true)} mode ${vmode:-none}, physical mode ${pmode:-none}"
    stop_virtual_display
    virtual_display_pid=""
    if [[ "$requirement" == required ]]; then
      echo "Could not configure the native 2x review display" >&2
      return 1
    fi
    big=$(printf '%s\n' "$list" | grep -E "mode [0-9]+: res:1920x1080" | head -1 | sed -E 's/^ *mode ([0-9]+):.*/\1/' || true)
    [[ -z "$phys" || -z "$big" ]] || displayplacer "id:$phys mode:$big" || true
    sleep 3
  fi
  echo "display: $(system_profiler SPDisplaysDataType 2>/dev/null | grep -E 'Resolution|UI Looks like|Main Display' | head -6 | xargs || true)"
}
