import 'dart:async';

import 'package:clock/clock.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_state.dart';
import '../data/family_data.dart';
import '../data/family_extras.dart';
import '../design/app_icons.dart';
import '../design/components.dart';
import '../design/palette.dart';
import 'weather.dart';
import '../l10n.dart';
import '../screens/deferred_sections.dart';

String _deg(double v) => '${v.round()}°';

/// Dashboard tile: weather at home and what the children should wear.
class WeatherTile extends StatefulWidget {
  const WeatherTile({super.key, required this.engine, this.service});

  final SyncEngine engine;

  /// For tests.
  final WeatherService? service;

  @override
  State<WeatherTile> createState() => _WeatherTileState();
}

class _WeatherTileState extends State<WeatherTile> {
  WeatherService? _service;
  WeatherForecast? _forecast;
  var _loading = false;
  String? _placeKey;

  /// The tile stays on screen for hours (start page on a tablet, wall
  /// display): it looks again now and then and when the app comes back.
  Timer? _timer;
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    _init();
    _timer = Timer.periodic(const Duration(minutes: 5), (_) => _loadWhenOld());
    _lifecycle = AppLifecycleListener(onResume: _loadWhenOld);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _lifecycle?.dispose();
    super.dispose();
  }

  /// Loads again once the forecast is older than [WeatherService.maxAge].
  void _loadWhenOld() {
    final f = _forecast;
    if (!mounted || _loading) return;
    if (f == null ||
        clock.now().difference(f.fetched) >= WeatherService.maxAge) {
      _load();
    }
  }

  Future<void> _init() async {
    final service =
        widget.service ?? WeatherService(await SharedPreferences.getInstance());
    if (!mounted) return;
    setState(() => _service = service);
    _load();
  }

  @override
  void didUpdateWidget(WeatherTile old) {
    super.didUpdateWidget(old);
    final place = weatherPlace(widget.engine.places);
    if (place != null && '${place.latitude},${place.longitude}' != _placeKey) {
      _load();
    }
  }

  Future<void> _load({bool force = false}) async {
    final service = _service;
    final place = weatherPlace(widget.engine.places);
    if (service == null || place == null || !service.enabled) return;
    _placeKey = '${place.latitude},${place.longitude}';
    setState(() {
      _forecast ??= service.cached(place);
      _loading = true;
    });
    final f = await service.forecast(place, force: force);
    if (mounted) {
      setState(() {
        _forecast = f ?? _forecast;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = FamioColors.of(context);
    final service = _service;
    final place = weatherPlace(widget.engine.places);
    final now = clock.now();
    final kids = widget.engine.children
        .where((k) => k.ageInMonths(now) < 12 * 12)
        .toList();
    Widget frame(Widget child, {VoidCallback? onTap, String? badge}) =>
        SoftCard(
          color: c.tint(FamioSection.location),
          onTap: onTap,
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconBlob(
                    AppIcons.cloudSun,
                    color: c.strong(FamioSection.location),
                    background: c.surface.withValues(alpha: 0.7),
                    size: 42,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      kids.isEmpty
                          ? tr.weatherWeather
                          : tr.weatherWeatherAndClothing,
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  if (badge != null)
                    Text(badge, style: theme.textTheme.headlineSmall),
                ],
              ),
              const SizedBox(height: 14),
              child,
            ],
          ),
        );

    if (service == null) return frame(const SizedBox(height: 20));
    if (!service.enabled) {
      return frame(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr.weatherWhatShouldKidsWear,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            FilledButton.tonal(
              onPressed: () async {
                await service.setEnabled(true);
                if (mounted) setState(() {});
                _load(force: true);
              },
              child: Text(tr.weatherTurnWeather),
            ),
          ],
        ),
      );
    }
    if (place == null) {
      // Asked for right here: "Standort → Orte" is not there without a
      // server, or where the family switched it off (#702).
      return frame(
        !_mayPlace
            ? Text(
                tr.weatherUnderLocationPlacesAdd,
                style: theme.textTheme.bodySmall,
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr.weatherWhereIsHome, style: theme.textTheme.bodySmall),
                  const SizedBox(height: 10),
                  FilledButton.tonal(
                    onPressed: () => _setHome(null),
                    child: Text(tr.weatherSetHome),
                  ),
                ],
              ),
      );
    }
    final f = _forecast;
    if (f == null) {
      return frame(
        _loading
            ? const LinearProgressIndicator()
            : Text(
                tr.weatherWeatherNotReachableRight,
                style: theme.textTheme.bodySmall,
              ),
      );
    }
    // Weather of hours ago is not "now", and no ground for clothing tips.
    final outdated = now.difference(f.fetched) > WeatherService.outdatedAfter;
    if (outdated) {
      return frame(
        onTap: () => _showDetails(context, f, place, kids, outdated: true),
        badge: weatherEmoji(f.now.code),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr.weatherAsOfTempText(
                _asOf(f.fetched, now),
                _deg(f.now.temperature),
                weatherText(f.now.code),
              ),
              style: theme.textTheme.bodyLarge,
            ),
            if (kids.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  tr.weatherTipsNeedCurrentData,
                  style: theme.textTheme.bodySmall,
                ),
              ),
            if (_loading)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: LinearProgressIndicator(minHeight: 2),
              ),
          ],
        ),
      );
    }
    // In the evening the tile tells what the children sleep in; the
    // details show both.
    final hour = now.hour;
    final night = hour >= 17 || hour < 6
        ? <String, NightAdvice>{for (final k in kids) k.id: ?nightAdvice(k, f)}
        : const <String, NightAdvice>{};
    return frame(
      onTap: () => _showDetails(context, f, place, kids),
      badge: weatherEmoji(f.now.code),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            night.isEmpty
                ? tr.weatherTempTextFeelsLike(
                    _deg(f.now.temperature),
                    weatherText(f.now.code),
                    _deg(f.now.apparent),
                  )
                : tr.weatherTempTextDownLow(
                    _deg(f.now.temperature),
                    weatherText(f.now.code),
                    _deg(night.values.first.low),
                  ),
            style: theme.textTheme.bodyLarge,
          ),
          for (final k in kids.take(4))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: night.containsKey(k.id)
                          ? tr.weatherNameTonight(k.name)
                          : '${k.name}: ',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    TextSpan(
                      text:
                          night[k.id]?.items.join(', ') ??
                          clothingAdvice(k, f).items.take(3).join(', '),
                    ),
                  ],
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: LinearProgressIndicator(minHeight: 2),
            ),
        ],
      ),
    );
  }

  /// Not on a wall display with an account of its own.
  bool get _mayPlace =>
      widget.engine.myRole != MemberRole.service &&
      widget.engine.mayWrite(Collections.places);

  Future<void> _setHome(Place? place) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => homePlacePage(place),
    ),
  );

  /// "08:30", or with the day when it is not today's.
  static String _asOf(DateTime fetched, DateTime now) =>
      DateUtils.isSameDay(fetched, now)
      ? DateFormat.jm(appLanguage).format(fetched)
      : DateFormat.MMMd(appLanguage).add_jm().format(fetched);

  void _showDetails(
    BuildContext context,
    WeatherForecast f,
    Place place,
    List<Child> kids, {
    bool outdated = false,
  }) {
    final locationHidden = AppScope.read(
      context,
    ).hiddenModules.contains(ServerSettings.locationModule);
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      // Below the status bar, so the handle stays reachable.
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) {
        final theme = Theme.of(context);
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr.weatherEmojiTempPlace(
                          weatherEmoji(f.now.code),
                          _deg(f.now.temperature),
                          place.name,
                        ),
                        style: theme.textTheme.headlineSmall,
                      ),
                    ),
                    IconButton(
                      tooltip: tr.commonClose,
                      icon: const Icon(AppIcons.x),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
                Text(
                  tr.weatherTextFeelsLikeFelt(
                    weatherText(f.now.code),
                    _deg(f.now.apparent),
                    f.now.windKmh == null
                        ? ''
                        : tr.weatherWindSpeedKmH(f.now.windKmh!.round()),
                    f.now.uvIndex == null
                        ? ''
                        : ' · UV ${f.now.uvIndex!.toStringAsFixed(0)}',
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 86,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final h in f.hours.take(12))
                        Container(
                          width: 58,
                          margin: const EdgeInsets.only(right: 6),
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          decoration: BoxDecoration(
                            color: FamioColors.of(context).surfaceSoft,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Column(
                            children: [
                              Text(
                                DateFormat.j(appLanguage).format(h.time),
                                style: theme.textTheme.labelSmall,
                              ),
                              Text(weatherEmoji(h.code)),
                              Text(_deg(h.temperature)),
                              if ((h.precipitationProbability ?? 0) >= 20)
                                Text(
                                  '${h.precipitationProbability}%',
                                  style: theme.textTheme.labelSmall,
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                if (outdated && kids.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    tr.weatherTipsNeedCurrentData,
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                for (final k in outdated ? const <Child>[] : kids) ...[
                  const SizedBox(height: 16),
                  () {
                    final advice = clothingAdvice(k, f);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${k.name} · ${advice.summary}',
                          style: theme.textTheme.titleMedium,
                        ),
                        for (final item in advice.items) Text('• $item'),
                        for (final e in advice.extras)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              e,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    );
                  }(),
                ],
                if (!outdated &&
                    kids.isNotEmpty &&
                    nightAdvice(kids.first, f) != null) ...[
                  const SizedBox(height: 24),
                  Text(
                    tr.weatherNightOutsideDownLow(
                      _deg(nightAdvice(kids.first, f)!.low),
                    ),
                    style: theme.textTheme.titleLarge,
                  ),
                  for (final k in kids)
                    if (nightAdvice(k, f) case final n?) ...[
                      const SizedBox(height: 12),
                      Text(
                        '${k.name} · ${n.summary}',
                        style: theme.textTheme.titleMedium,
                      ),
                      for (final item in n.items) Text('• $item'),
                    ],
                  const SizedBox(height: 8),
                  for (final h in {
                    for (final k in kids) ...?nightAdvice(k, f)?.hints,
                  })
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        h,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
                // Where "Standort → Orte" is not there to do it.
                if (_mayPlace && locationHidden)
                  TextButton.icon(
                    icon: const Icon(AppIcons.mapPin, size: 18),
                    label: Text(tr.weatherChangeHome),
                    onPressed: () {
                      Navigator.pop(context);
                      _setHome(place);
                    },
                  ),
                const SizedBox(height: 16),
                Text(
                  tr.weatherDuringDayRulesThumb(
                    DateFormat.jm(appLanguage).format(f.fetched),
                  ),
                  style: theme.textTheme.bodySmall,
                ),
                TextButton(
                  onPressed: () async {
                    await _service?.setEnabled(false);
                    if (context.mounted) Navigator.pop(context);
                    if (mounted) setState(() => _forecast = null);
                  },
                  child: Text(tr.weatherTurnOffWeatherDevice),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
