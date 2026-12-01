import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:e_season_station/api.dart';
import 'package:e_season_station/screens/scan_screen.dart';

http.Response _json(int status, Object body) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

Future<StationApi> _api(Future<http.Response> Function(http.Request) rest) async {
  SharedPreferences.setMockInitialValues({});
  final api = StationApi(
    baseUrl: 'http://test.local',
    client: MockClient((req) async {
      if (req.url.path == '/api/auth/staff/login') {
        return _json(200, {'token': 'tok', 'staff': {'id': 's', 'fullName': 'Station', 'role': 'station_staff'}});
      }
      if (req.url.path == '/api/ticket-public-key') return http.Response('-----BEGIN PUBLIC KEY-----\nx\n', 200);
      return rest(req);
    }),
  );
  await api.login('station@eseason.test', 'x');
  return api;
}

ScanResult _valid({String? next, bool offline = false, bool withJourney = true, String? note}) => ScanResult(
      result: 'valid',
      message: 'Valid ticket',
      holderName: 'Kasun Perera',
      fromStation: 'Colombo Fort',
      toStation: 'Galle',
      ticketClass: 'second',
      validFrom: '2026-12-01',
      validTo: '2026-12-31',
      ticketId: 'ticket-1',
      offline: offline,
      journey: withJourney ? JourneyState(next: next, stationNote: note) : null,
    );

Future<void> _pump(WidgetTester tester, StationApi api, ScanResult r) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  await tester.binding.setSurfaceSize(const Size(420, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(home: ResultScreen(api: api, result: r)));
  await tester.pump();
}

bool _enabled(WidgetTester tester, String label) =>
    tester.widget<FilledButton>(find.widgetWithText(FilledButton, label)).onPressed != null;

void main() {
  testWidgets('before the start is recorded only Start can be pressed', (tester) async {
    await _pump(tester, await _api((r) async => _json(404, {})), _valid(next: 'start'));
    expect(_enabled(tester, 'Start station'), isTrue);
    expect(_enabled(tester, 'End station'), isFalse);
  });

  testWidgets('after the start only End can be pressed', (tester) async {
    await _pump(tester, await _api((r) async => _json(404, {})), _valid(next: 'end'));
    expect(_enabled(tester, 'Start station'), isFalse);
    expect(_enabled(tester, 'End station'), isTrue);
  });

  testWidgets('once all 5 journeys are used neither can be pressed', (tester) async {
    await _pump(tester, await _api((r) async => _json(404, {})), _valid(next: null));
    expect(_enabled(tester, 'Start station'), isFalse);
    expect(_enabled(tester, 'End station'), isFalse);
    expect(find.text('All 5 journeys of today are recorded.'), findsOneWidget);
  });

  testWidgets('pressing Start records it, then only End is left', (tester) async {
    http.Request? seen;
    final api = await _api((r) async {
      seen = r;
      return _json(200, {'ticketId': 'ticket-1', 'journey': {'next': 'end', 'startedAt': '2026-12-01 03:00:00', 'endedAt': null}});
    });
    await _pump(tester, api, _valid(next: 'start'));
    await tester.tap(find.text('Start station'));
    await tester.pumpAndSettle();
    expect(seen!.url.path, '/api/staff/tickets/checkin');
    expect(jsonDecode(seen!.body), {'ticketId': 'ticket-1', 'kind': 'start'});
    expect(find.text('Start recorded.'), findsOneWidget);
    expect(_enabled(tester, 'Start station'), isFalse);
    expect(_enabled(tester, 'End station'), isTrue);
  });

  testWidgets('pressing End lets the next journey (return trip) start', (tester) async {
    final api = await _api((r) async => _json(200, {'ticketId': 'ticket-1', 'journey': {'next': 'start', 'trip': 1, 'tripsDone': 1, 'maxTrips': 5}}));
    await _pump(tester, api, _valid(next: 'end'));
    await tester.tap(find.text('End station'));
    await tester.pumpAndSettle();
    expect(find.text('End recorded.'), findsOneWidget);
    expect(_enabled(tester, 'End station'), isFalse);
    expect(_enabled(tester, 'Start station'), isTrue);
    expect(find.text('Journey 1 done. Start the next one here?'), findsOneWidget);
  });

  testWidgets('the fifth End closes the day', (tester) async {
    final api = await _api((r) async => _json(200, {'ticketId': 'ticket-1', 'journey': {'next': null, 'trip': 5, 'tripsDone': 5, 'maxTrips': 5}}));
    await _pump(tester, api, _valid(next: 'end'));
    await tester.tap(find.text('End station'));
    await tester.pumpAndSettle();
    expect(_enabled(tester, 'Start station'), isFalse);
    expect(_enabled(tester, 'End station'), isFalse);
  });

  testWidgets('a refused step shows the server message and changes nothing', (tester) async {
    final api = await _api((r) async => _json(409, {'error': {'code': 'wrong_journey_step', 'message': 'That step was just recorded by someone else'}}));
    await _pump(tester, api, _valid(next: 'start'));
    await tester.tap(find.text('Start station'));
    await tester.pumpAndSettle();
    expect(find.text('That step was just recorded by someone else'), findsOneWidget);
    expect(_enabled(tester, 'Start station'), isTrue);
  });

  testWidgets('a station that does not fit the ticket route blocks both buttons and says why', (tester) async {
    const note = 'This ticket is for Colombo Fort to Galle. A journey cannot start at Panadura';
    await _pump(tester, await _api((r) async => _json(404, {})), _valid(next: 'start', note: note));
    expect(find.text(note), findsOneWidget);
    expect(_enabled(tester, 'Start station'), isFalse);
    expect(_enabled(tester, 'End station'), isFalse);
  });

  testWidgets('offline checks and invalid tickets offer no Start or End', (tester) async {
    final api = await _api((r) async => _json(404, {}));
    await _pump(tester, api, _valid(offline: true, withJourney: false));
    expect(find.text('Start station'), findsNothing);
    expect(find.text('Start and End need an internet connection.'), findsOneWidget);

    await _pump(tester, api, const ScanResult(result: 'expired', message: 'Ticket has expired', ticketId: 't'));
    expect(find.text('Start station'), findsNothing);
  });

  test('ScanResult reads the ticket id and the journey from the server answer', () {
    final r = ScanResult.fromJson({
      'result': 'valid', 'message': 'Valid ticket', 'ticketId': 't9',
      'journey': {'next': 'end', 'trip': 2, 'tripsDone': 1, 'maxTrips': 5, 'startedAt': '2026-12-01 03:00:00', 'endedAt': null},
      'holder': {'name': 'A'},
    });
    expect(r.ticketId, 't9');
    expect(r.journey!.next, 'end');
    expect(r.journey!.trip, 2);
    expect(r.journey!.tripsDone, 1);
    expect(ScanResult.fromJson({'result': 'expired'}).journey, isNull);
    expect(JourneyState.fromJson({'next': 'start', 'stationNote': 'x'}).stationNote, 'x');
  });
}
