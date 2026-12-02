# Native Loom Charts

> The engine parts of this page are mirrored to the engine repo as [docs/charts.md](https://github.com/TelegramMessenger/Loom/blob/main/docs/charts.md). Edit them there first, then copy the change here. The Telegram parts (the GraphUI inventory, the `StatsChart` prelude composite and the statistics parity runs) live only here.

First-class declarative chart elements drawn directly by the Loom engine (`CALayer` sublayers — no legacy `NSView` or `GraphUI` host). Charts work in any `.loom` document, including Telegram statistics screens, future plugins, and widgets.

## 1. GraphUI / GraphCore Inventory

Every chart type and behaviour previously hosted via `GraphUI` (`ChartView` / `ChartStackSection` / `GraphCore`) across Telegram macOS:

| Legacy `ChartItemType` | GraphCore Controller | Visual & Behaviour | Screens |
|---|---|---|---|
| `.lines` | `GeneralLinesChartController` | Multi-series 2pt polylines, left Y-axis + gridlines + baseline, X date labels (`MMM d`), hover crosshair + hollow ring bullets + tooltip | Channel (Growth, Followers, Notifications), Group (Growth, Members, Actions), Poll (Vote Timeline) |
| `.twoAxis` | `TwoAxisLinesChartController` | Dual independent Y-axes (left in series 0 color, right in series 1 color, aligned tick count) | `StatisticsChartsLoomLab` (`twoaxis`) |
| `.area` | `PercentPieChartController(initiallyZoomed: false)` | 100% normalized stacked area (`0, 25, 50, 75, 100`), tooltip `%` column + raw count, click zooms client-side into 7-day pie chart with paged 1-day preview and "Zoom Out" pill | Group (Top Weekdays), lab (`area`, `zoom`) |
| `.pie` | `PercentPieChartController()` | 100% stacked area that drills down to a single day's pie | Channel (Languages), Group (Languages), lab (`pie`) |
| `.bars` | `StackedBarsChartController` | Contiguous stacked bars over `[x - barWidth, x]`, Y-axis from 0, hover dims non-hovered columns to 50% toward card background, tooltip adds `Total` row when >1 series visible | Channel (Views/Followers by Source, Reactions, Story Reactions), Group (New Members by Source, Messages), Message (Reactions) |
| `.currency("TON" \| "XTR")` | `StackedBarsChartController(currency:rate:)` | Single-series stacked bars; left Y-axis formatted in TON (`/ 1e9`, diamond icon) or XTR (tilted star icon); right Y-axis `~$USD` via `rate`; tooltip shows currency + `~$USD` rows | Monetization Revenue (Ad Revenue TON, Stars Revenue XTR), Stars Dashboard (Revenue XTR) |
| `.step` | `StepBarsChartController` | Unstacked 2pt stepped polylines (`H` then `V`), hover crosshair + bullets, async detail zoom via `loadDetails` | Lab (`step`, `zoom-step`) |
| `.hourlyStep` | `StepBarsChartController(hourly: true)` | Stepped lines with X values `0...23`, `H:00` axis labels, blank header range title | Channel (Views by Hours), Group (Top Hours), Monetization (Impressions) |
| `.twoAxisStep` | `TwoAxisStepBarsChartController` | Dual-axis stepped polylines, crosshair and bullets anchored at step midpoint (`-barWidth / 2`), async detail zoom to hourly / 5-min data | Channel (Interactions, Story Interactions), Message (daily Interactions; rendered without a detail loader) |
| `.twoAxisHourlyStep` | `TwoAxisStepBarsChartController(hourly: true)` | Dual-axis stepped lines with UTC `HH:mm` X-axis labels | Message (Interactions, `delta == 3600`) |
| `.twoAxis5MinStep` | `TwoAxisStepBarsChartController(min5: true)` | Dual-axis stepped lines with 5-minute UTC `HH:mm` X-axis labels | Message (Interactions, `delta == 300`) |

Note: `channel.booststats.loom` contains no charts; `DataUsageUI` uses the existing Loom-drawn `PieChart` element (`packages/Loom/Sources/LoomUI/PieChart.swift`), which remains unchanged for ring/donut storage breakdowns.

## 2. Element API

Charts decompose into three composable Loom elements that share state via `$range` and `$visible` bindings, plus the `StatsChart` prelude composite for Telegram statistics cards.

### `Chart`

Draws the interactive plot canvas, axes, gridlines, header date range, zoom-out control, hover indicators, tooltip, and optional skeleton/error placeholder.

```loom
state range = [0.0, 1.0]
state visible = ["y0", "y1"]

Chart(
    type: .line,
    series: data.series,
    x: data.x,
    range: $range,
    visible: $visible,
    dualAxis: false,
    xFormat: .auto,
    currency: "",
    rate: 0.0,
    zoomable: false,
    zoomed: false,
    zoomToPie: false,
    header: true,
    title: "",
    style: .glass,
    animated: true,
    loading: false,
    skeletonSeries: 0,
    error: "",
    minRange: 0.05
)
    .height(250)
    .onZoom { loadDetail(x) }
    .onZoomOut { closeDetail() }
```

Supported `type` values:
- `.line` — multi-series anti-aliased polylines (2pt stroke, round joins/caps).
- `.area` — polylines with vertical gradient fill under each curve (30% -> 0% alpha, matching `GraphCore2`'s `fillsArea`).
- `.stackedArea` — unnormalized stacked area ribbons from 0.
- `.bars` — grouped (side-by-side) unstacked bars per X bucket.
- `.stackedBars` — contiguous stacked vertical bars spanning `[x - barWidth, x]`, with hover column highlight / non-hovered dimming.
- `.percent` — 100% normalized stacked area (`0, 25, 50, 75, 100` Y ticks) with percentage + raw value tooltip; supports client-side zoom into 7-day `.pie` when `zoomToPie: true`.
- `.step` — stepped horizontal-then-vertical polylines (`StepBarsChartController` geometry), midpoint crosshair alignment when `dualAxis: true`.
- `.pie` — proportional pie chart over the visible `[range.0, range.1]` sum per series, with inline `%` labels on slices >= 4.5% and radial hover pop-out.

`options:` record (or individual sugar parameters packed into `chartOptions` at compile time):
- `dualAxis: Bool` (default `false`) — independent left/right Y axes colored by series 0 / series 1 with aligned tick count.
- `xFormat: .auto | .day | .hour | .minutes5 | .timeOfDay` (default `.auto`) — controls X-axis tick formatting and header title format (`timeOfDay` = `0..23` integer hours with `H:00` labels and no range header).
- `currency: "" | "TON" | "XTR"` and `rate: Double` — formats left Y-axis with TON (`/ 1e9` + diamond glyph) or XTR (star glyph) and draws a right Y-axis in `~$USD`.
- `zoomable: Bool` — shows detail chevron in tooltip and dispatches `.onZoom` (or activates client-side `.percent` -> `.pie` zoom when `zoomToPie: true`).
- `zoomed: Bool` — displays the "Zoom Out" pill in the top-left header and dispatches `.onZoomOut` on click.
- `zoomToPie: Bool` — enables built-in client-side zoom from `.percent` into a 7-day `.pie` view (with 1-day paged preview window and "Zoom Out" pill) without requiring a host round-trip.
- `header: Bool` (default `true`) & `title: String` (default `""`, auto-formatted date range when empty).
- `style: .glass | .classic | .glassFill` (default `.glass`).
- `animated: Bool` (default `true`).
- `loading: Bool`, `skeletonSeries: Int` — renders a pure Core Animation shimmer skeleton matching the legacy chart skeleton geometry (`308 + legendHeight`).
- `error: String` — centered status message placeholder (`338pt` tall).
- `strings: Record` — optional localized strings (`zoomOut`, `total`, `all`, `revenueTon`, `revenueXtr`).
- `paged: Bool` — hints single-step snapping for zoomed pie ranges.

Actions:
- `.onZoom { ... }` — receives implicit `x` (`Double`, Unix timestamp seconds or X coordinate) and `index` (`Int`).
- `.onZoomOut { ... }` — no parameters; triggers when the user clicks the "Zoom Out" button.

### A compact chart in a card

One series, no header and a fixed height. `range:` and `visible:` are optional.

```loom
state series = [["id": "y0", "name": "Orders", "color": "#2481cc", "values": [3.0, 5.0, 2.0, 6.0, 4.0, 7.0, 5.0]]]
state x = [1704067200.0, 1704153600.0, 1704240000.0, 1704326400.0, 1704412800.0, 1704499200.0, 1704585600.0]

VStack(spacing: 8, alignment: .leading) {
    Text("This week").font(.headline)
    Chart(type: .bars, series: series, x: x, header: false).height(140)
}.padding(12).background(.card).cornerRadius(10)
```

### `ChartPreview`

The 48pt interactive range selector strip below `Chart`. Draws a cached mini-plot over the full `[0, 1]` domain, dimmed side masks, and a draggable selection window with left/right resize handles and center pan.

```loom
ChartPreview(
    type: .line,
    series: data.series,
    x: data.x,
    range: $range,
    visible: $visible,
    dualAxis: false,
    style: .glass,
    minRange: 0.05,
    paged: false
)
    .height(48)
```

- Dragging the left/right handles (25pt hit zones) resizes the window while enforcing `minRange`.
- Dragging the center pans the window clamped to `[0, 1]`.
- Double-clicking resets to `[0, 1]`.
- Writing `$range` mutates only `.chartRange` (`affectsLayout = false`), causing zero relayout passes.

### `ChartLegend`

Wrapped flow of toggleable series pills below `ChartPreview`.

```loom
ChartLegend(
    series: data.series,
    visible: $visible,
    style: .glass,
    animated: true
)
```

- Intrinsic height is `0` when `series.count <= 1`; otherwise matches legacy `ChartVisibilityItem.generateItemsFrames` (30pt pill height, 8pt horizontal/vertical spacing, 16pt side padding, `ceil(textWidth(14pt medium) + 40)` width).
- Click toggles a series; attempting to hide the last visible series plays a horizontal shake animation.
- Long-press (0.4s) solos the pressed series (or restores all series if already solo).
- Writing `$visible` mutates only `.chartVisible` (`affectsLayout = false`).

### Telegram Prelude: `StatsChart`

```loom
StatsChart(chart: graph.chart, detail: chartDetails[graph.id])
```

Composes `Chart`, `ChartPreview`, and `ChartLegend` in a statistics card. The legend has zero height for one series. Loaded cards have a 250 pt plot, a 48 pt preview, and a 10 pt gap before the legend. Skeletons reserve `308 + legendHeight` points. Error cards reserve 338 points.

The chart record supplies `id`, `state`, `source` (the graph revision), `type`, `options`, `range`, `x`, and `series` for loaded graphs. The channel screen handles `statsChartZoom(source, x)` by requesting the current graph's detail from `channelStatistics.loadChartDetail`. It keeps the response keyed by chart ID and uses it only while the source revision matches. `statsChartZoomOut(id)` clears that detail. Both the chart and its preview use the selected dataset, and restore the overview window on zoom out. The overview tiles are drawn in `statistics.overview.loom` from the records of `StatisticsLoomCharts.overview` / `overviewSkeleton`.

## 3. Compact Columnar Data Model

Charts use columnar arrays instead of per-point records so 10k+ points stay compact in Loom's value tree (`LoomRuntimeLimits.valueNodes`) and copy/compare in O(1) via shared Swift array storage identity:

```loom
{
    x: [1704067200.0, 1704153600.0, ...],
    series: [
        {
            id: "y0",
            name: "Joined",
            color: "#34C759",
            darkColor: "#30D158",
            values: [120.0, 145.0, ...]
        }
    ]
}
```

- `StatisticsLoomCharts` uses GraphCore's throwing `ChartsCollection(from:)` parser on the host. It publishes the collection's Unix seconds or hour-of-day coordinates and one numeric list per series as Loom `Value.list` buffers. A repeated graph reuses its record and array storage.
- The renderer handles up to 256 series. It normalizes non-finite samples, orders X coordinates with their matching series values, and bounds extreme finite coordinates before plotting. The legend reads series metadata alone.
- `ChartDataCache` fingerprints the underlying storage pointers of `x` and `series` so range drags, hover scrubs, and legend toggles hit cache in O(1) with zero array re-extraction.
- For series with `N > 256`, `ChartSeries` builds a 64-element block min/max table (`blockMins`, `blockMaxs`) once on load, so a visible Y-range query can scan block extrema and the partial blocks at its ends.

## 4. Rendering, Decimation & Performance Architecture

1. **Range binding**. Dragging updates the preview handles and its companion plot directly. A bound range writes one state slot. A range-only state update takes the renderer's paint path without reconfiguring series or measuring the tree. Other consumers of the state still update normally.
2. **Layered separation of concerns**:
   - `ChartLayer` keeps axis rules and cached glyph images in their own layers. Moving X ticks repositions glyph layers. The Y axis updates when its scale changes. The legend keeps its chip and label layers through range changes.
   - Hovering across points redraws ONLY `overlayLayer` and repositions `tooltipLayer` — `plotLayer` and `axesLayer` are untouched (unless a `.bars`/`.stackedBars`/`.pie` hover highlight changes).
   - `ChartPreviewLayer` caches one image over `[0, 1]` and moves the selection layers as the handles drag.
3. **Windowing & Min-Max Decimation**:
   - `visibleIndexWindow(x:range:)` uses binary search (`O(log N)`) with 1-point bleed on each side for clean clipping.
   - Dense line, area and step plots retain each backing-pixel column's minimum and maximum in sample order, plus the window endpoints. Sparse plots keep every sample. Bars and stacked areas bound their bucket count to the plot width.
   - The plot worker reuses sample and path-building buffers. It builds the next Cartesian frame while the current one stays visible, with one frame in flight and one pending range. The main thread presents the completed geometry and the matching axes together.
4. **Animations**:
   - Visibility weights (`0...1` per series), Y-axis bounds (`min...max`), axis cross-fade alpha, bar hover dim factor, pie pop-out, and reveal clip animate smoothly via `loomFrames(maxFps: 0)` (`220ms` ease-out cubic).
   - When all targets settle (or `reduceMotion` / `animated == false`), the frame clock stops completely (0 idle CPU).
   - Loading skeleton uses a pure Core Animation `CAGradientLayer` + `CAShapeLayer` mask (0 main-thread frame work).

## 5. Axes, Formatting & Zoom

- **Single Y-axis**: GraphUI derives the tick interval from the visible value span and an 85 pt target spacing, using the anchors `8, 5, 2.5, 2, 1 × 10^k`. The upper boundary is excluded from labels. Values use a space as the grouping separator and switch to `K` at 10,000 and `M` at 1,000,000.
- **Dual Y-axis**: Each axis uses its own interval and its series color. The visible axes share the greater tick count so their gridlines align.
- **Percent Y-axis**: Fixed `[0, 25, 50, 75, 100]` ticks.
- **Currency Y-axis**: Left axis shows TON (`value / 1e9`, up to nine trimmed decimals and a diamond icon) or XTR (decimal and a star icon). The right axis shows the converted value with a `~$` prefix and one or three decimal places.
- **X-axis**: A power-of-two stride anchors to the last sample. GraphUI uses 50 pt spacing for daily labels and 40 pt for intraday labels. Tick labels use `MMM d` or `HH:mm` in the system time zone. Date headings and tooltips use Foundation’s medium and full date styles, with UTC day boundaries for single-day range titles.
- **Zoom**:
  - **Async server zoom** (`.step`, `.twoAxisStep`, or any chart with `zoomable: true` and `.onZoom`): clicking the hovered point or tooltip fires `.onZoom` with `{ x, index }`; the host fetches the detail graph and the document swaps `series`, `x`, and `xFormat` and sets `zoomed: true`. Clicking "Zoom Out" fires `.onZoomOut`.
  - **Built-in percent -> pie zoom** (`type: .percent`, `zoomToPie: true`): clicking a day shows that day's pie and a local preview for up to seven days around it. The preview snaps one day at a time. Zooming out restores the previous range. A shared `$range` stays at the overview range while the pie preview is active.

## 6. Theme Tokens (Dark and Light)

All chrome colors derive automatically from `LoomTheme` (`text`, `secondary`, `accent`, `card`, `background`, `separator`, `surface`, `isDark`) without hardcoding app themes:

| Role | Light | Dark |
|---|---|---|
| Gridlines | GraphUI day helper lines | GraphUI night helper lines |
| Baseline | GraphUI day strong lines | GraphUI night strong lines |
| Axis labels | `secondary` | `secondary` |
| Header title | `text` (14pt bold) | `text` (14pt bold) |
| Hover line | `separator` | `separator` |
| Tooltip surface | `card` / glass backdrop + hairline border | `card` / glass backdrop + hairline border |
| Preview side tint | `track` @ 64% | `track` @ 64% |
| Preview glass frame | Blue-gray stroke and light handles | Blue-gray stroke and dark handles |
| Legend chip (on) | Series color fill, white text + top glass sheen | Series darkColor fill, white text + top glass sheen |
| Legend chip (off) | Clear fill, series color border & text | Clear fill, series darkColor border & text |
| Series colors | Series `color` (light hex/token) | Series `darkColor` fallback `color` |

## 7. Accessibility

- `Chart`: exposed as `.image` / chart summary (`title`, visible series count, range bounds, and currently focused value when hovered).
- `ChartPreview` exposes a slider with a percentage range and actions to shorten, lengthen, or reset the period. Pie detail exposes Previous and Next.
- `ChartLegend`: exposes each series chip as a `.checkBox` toggle (`value = 1/0`) with localized series name.


## 8. Release verification and performance

`GraphUI` and the legacy Debug parity lab scenes (`stats.charts` and the legacy `InputDataController` chart-drag side) have been retired.

`statscharts` in Release `screen-lab` measures initial render and loaded updates for the normal page, skeleton handoff and a 10,000-point line chart. `--chart-drag` moves the right handle on a display link for the Loom side and reports instructions, frame timing and physical memory.

```sh
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=diff.ignoreSubmodules GIT_CONFIG_VALUE_0=all
tools/loom/compile-screens.sh

nice -n 10 ../loom-ui-refactoring/tools/testcache.sh "$PWD" -- \
  -j 4 -Xswiftc -num-threads -Xswiftc 4 \
  --filter 'ChartMathTests|ChartRendererTests|StatsChartTests|LeakTests|ChannelStatsFlowTests|GroupStatsFlowTests|MessageStatsFlowTests|MessagePollStatsFlowTests|FragmentMonetizationFlowTests|FragmentStarMonetizationFlowTests|BundledScreensTests'

nice -n 10 tools/screen-lab/build.sh -j 4 -Xswiftc -num-threads -Xswiftc 4
screen_lab=tools/screen-lab/.build/out/Products/Release/screen-lab
chart_results="$(mktemp -d "$PWD/packages/Loom/.build/chart-results.XXXXXX")"
for variant in page skeleton long; do
  "$screen_lab" statscharts "$variant" --runs 3 --count 5 --out "$chart_results/$variant"
done
for variant in page skeleton drag drag-long; do
  for dark in 0 1; do
    chart_theme=(env -u SCREENLAB_DARK)
    if [ "$dark" = 1 ]; then chart_theme=(env SCREENLAB_DARK=1); fi
    if [ "$variant" = drag ] || [ "$variant" = drag-long ]; then
      "${chart_theme[@]}" "$screen_lab" --shot statscharts "$variant" "$chart_results/$variant-$dark" --act chart-drag
    else
      "${chart_theme[@]}" "$screen_lab" --shot statscharts "$variant" "$chart_results/$variant-$dark" --update
    fi
  done
done
for variant in drag drag-long; do
  for run in 1 2 3; do
    "$screen_lab" --chart-drag "$variant" loom --seconds 4 || exit
  done > "$chart_results/$variant-perf.txt"
done

nice -n 10 swift build --package-path tools/loom-lab -c release -j 4 -Xswiftc -num-threads -Xswiftc 4
chart_gallery="$(swift build --package-path tools/loom-lab -c release --show-bin-path)/LoomLab"
"$chart_gallery" --editor-shot gallery:charts "$chart_results/gallery-day.png" tree
"$chart_gallery" --editor-shot gallery:charts "$chart_results/gallery-night.png" tree dark
```

Review the screenshots and compare three-run medians against a base build for open and update instructions, main-thread drag instructions, handler and display gap percentiles, and mounted and peak memory. The drag runs require a 120 Hz display and use an 8.33 ms frame budget.
