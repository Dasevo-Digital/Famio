part of '../location_screens.dart';

class LocationHistoryScreen extends StatefulWidget {
  const LocationHistoryScreen({super.key, required this.member});

  final FamilyMember member;

  @override
  State<LocationHistoryScreen> createState() => _LocationHistoryScreenState();
}

class _LocationHistoryScreenState extends State<LocationHistoryScreen>
    with FollowsToday {
  @override
  DateTime get today => DateUtils.dateOnly(clock.now());

  DateTime get _day => picked ?? today;
  late Future<List<LocationFix>> _points = _load();

  Future<List<LocationFix>> _load() =>
      AppScope.read(context).engine!.api.locationHistory(
        memberId: widget.member.id,
        from: _day,
        to: DateUtils.addDaysToDate(_day, 1),
      );

  void _pick(DateTime day) {
    pick(day == today ? null : day);
    _points = _load();
  }

  @override
  void todayChanged() => _points = _load();

  @override
  Widget build(BuildContext context) {
    final engine = AppScope.of(context).engine!;
    final c = FamioColors.of(context);
    final accent = Color(widget.member.color ?? 0xFF16927F);
    final today = this.today;
    final days = [
      for (var i = 0; i < 7; i++) DateUtils.addDaysToDate(today, -i),
    ];
    final time = DateFormat.jm(appLanguage);
    return SectionPage(
      section: FamioSection.location,
      title: tr.pregnancyHistory,
      subtitle: tr.historyNameLast7Days(widget.member.name),
      bodyPadding: EdgeInsets.zero,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (final d in days)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(
                        d == today
                            ? tr.commonToday
                            : d == DateUtils.addDaysToDate(today, -1)
                            ? tr.commonYesterday
                            : DateFormat.MEd(appLanguage).format(d),
                      ),
                      selected: d == _day,
                      onSelected: (_) => _pick(d),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder(
              future: _points,
              builder: (context, snapshot) {
                // The points of the day before stay in the snapshot while
                // those of another one are loading: the map was fitted to
                // them, and stayed there (#701).
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return EmptyHint(
                    icon: AppIcons.cloudSlash,
                    color: c.strong(FamioSection.location),
                    text: tr.historyHistoryNotAvailableError(snapshot.error),
                  );
                }
                final points = snapshot.data!;
                if (points.isEmpty) {
                  return EmptyHint(
                    icon: AppIcons.route,
                    color: c.strong(FamioSection.location),
                    text: tr.historyNoLocationWasShared,
                  );
                }
                final line = [
                  for (final p in points) LatLng(p.latitude, p.longitude),
                ];
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(24),
                          // Without a controller of its own: one shared by
                          // the days keeps where the map was.
                          child: FlutterMap(
                            key: ValueKey(_day),
                            options: MapOptions(
                              initialCenter: line.last,
                              initialZoom: 14,
                              initialCameraFit: line.length > 1
                                  ? CameraFit.coordinates(
                                      coordinates: line,
                                      padding: const EdgeInsets.all(40),
                                      maxZoom: 16,
                                    )
                                  : null,
                            ),
                            children: [
                              tileLayer(context),
                              CircleLayer(
                                circles: [
                                  for (final p in engine.places)
                                    CircleMarker(
                                      point: LatLng(p.latitude, p.longitude),
                                      radius: p.radius,
                                      useRadiusInMeter: true,
                                      color: c
                                          .strong(FamioSection.location)
                                          .withValues(alpha: 0.12),
                                    ),
                                ],
                              ),
                              PolylineLayer(
                                polylines: [
                                  Polyline(
                                    points: line,
                                    strokeWidth: 4,
                                    color: accent,
                                  ),
                                ],
                              ),
                              MarkerLayer(
                                markers: [
                                  for (final (i, p) in [
                                    (0, points.first),
                                    (1, points.last),
                                  ])
                                    Marker(
                                      point: LatLng(p.latitude, p.longitude),
                                      width: 64,
                                      height: 28,
                                      child: Container(
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: i == 0
                                              ? c.surface
                                              : c.fill(accent),
                                          borderRadius: BorderRadius.circular(
                                            14,
                                          ),
                                          border: Border.all(color: accent),
                                        ),
                                        child: Text(
                                          time.format(p.at.toLocal()),
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: i == 0
                                                ? c.text(accent)
                                                : Colors.white,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              attribution(context),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        tr.historyCountPositionsKmKm(
                          points.length,
                          time.format(points.first.at.toLocal()),
                          time.format(points.last.at.toLocal()),
                          decimal(_length(points) / 1000),
                        ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  static double _length(List<LocationFix> points) {
    var sum = 0.0;
    for (var i = 1; i < points.length; i++) {
      sum += distanceMeters(
        points[i - 1].latitude,
        points[i - 1].longitude,
        points[i].latitude,
        points[i].longitude,
      );
    }
    return sum;
  }
}
