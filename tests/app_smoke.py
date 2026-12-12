import argparse
import datetime
import json
import os
from pathlib import Path
import plistlib
import re
import signal
import struct
import subprocess
import tempfile
import time
import uuid
import zipfile


MARKER_NAME = 'SubLedger-smoke.json'


def seed_ledger(ledger, language='en'):
    ledger.parent.mkdir(parents=True, exist_ok=True)
    today = datetime.date.today()
    month_start = today.replace(day=1)
    months = [month_start]
    for _ in range(5):
        months.append((months[-1] - datetime.timedelta(days=1)).replace(day=1))

    # Exercise the iPhone's locale currency and the Arabic iPad's fallback currency.
    # Keep two charges in the coming week even when the run crosses a month boundary.
    primary, secondary = ('CNY', 'USD') if language == 'ar' else ('USD', 'CNY')
    payment_method = 'حساب Apple' if language == 'ar' else 'Apple Account'
    examples = [
        ('entertainment', 'monthly', months[-1], primary, False,
         ('Vinyl Radio', 10.99, 'Individual'), ('موجة', 28, 'فردي')),
        ('storage', 'monthly', today + datetime.timedelta(days=2), primary, False,
         ('Cirrus Drive', 2.99, '200 GB'), ('سحابة', 12, '٢٠٠ غيغابايت')),
        ('education', 'quarterly', today + datetime.timedelta(days=6), primary, False,
         ('Field Guide', 24, 'All courses'), ('دروب', 68, 'جميع الدورات')),
        ('productivity', 'yearly', today + datetime.timedelta(days=16), primary, False,
         ('North Studio', 48, 'Pro'), ('مرسم', 150, 'احترافي')),
        ('other', 'monthly', month_start, secondary, True,
         ('Daybook', 9, 'Standard'), ('مذكرتي', 4.99, 'أساسي')),
    ]

    def civil_day(day):
        return {'year': day.year, 'month': day.month, 'day': day.day}

    subscriptions = []
    for index, (category, cycle, renewal, currency, archived, english, arabic) in enumerate(examples, 1):
        name, amount, plan = arabic if language == 'ar' else english
        record = {
            'id': f'00000000-0000-4000-8000-{index:012d}',
            'name': name, 'amount': amount, 'currencyCode': currency,
            'category': category, 'cycle': cycle, 'status': 'active',
            'renewalDate': civil_day(renewal), 'startsOn': civil_day(months[-1]),
            'planName': plan, 'paymentMethod': payment_method, 'autoRenew': True,
            'managementURL': '', 'notes': '',
        }
        if archived:
            record['archived'] = True
            record['appearance'] = {'preset': 'aurora-motion'}
        subscriptions.append(record)

    subscriptions[0]['lifecycle'] = {
        'renewalMode': 'enabled', 'entitlement': 'valid', 'verification': 'userConfirmed',
    }
    subscriptions[1]['lifecycle'] = {'trackingPaused': True}
    reviewed = subscriptions[0]
    reviewed_day = civil_day(month_start)
    billing_reviews = [{
        'subscriptionID': reviewed['id'], 'date': reviewed_day,
        'amount': reviewed['amount'], 'currencyCode': reviewed['currencyCode'], 'state': 'refundPending',
    }]
    lifecycle_events = [{
        'id': '00000000-0000-4000-8000-000000000201',
        'subscriptionID': reviewed['id'], 'subscriptionName': reviewed['name'],
        'kind': 'reviewed', 'recordedAt': f'{today}T00:00:00Z',
        'effectiveOn': reviewed_day, 'after': 'refundPending', 'source': 'user',
    }]

    payments = []
    # A quarterly charge, a partial refund and a recent storage plan make the trend legible.
    payment_examples = [(0, month_start, 'paid'), (0, today, 'refund'), (1, months[1], 'paid'),
                        (2, months[3], 'paid'), (0, months[2], 'paid'), (0, months[1], 'paid'),
                        (0, months[3], 'paid'), (0, months[4], 'paid'), (0, months[5], 'paid'),
                        (1, months[2], 'paid'), (4, month_start, 'paid')]
    for index, (subscription_index, date, kind) in enumerate(payment_examples, 101):
        subscription = subscriptions[subscription_index]
        amount = 3 if kind == 'refund' else subscription['amount']
        payments.append({
            'id': f'00000000-0000-4000-8000-{index:012d}',
            'subscriptionID': subscription['id'], 'subscriptionName': subscription['name'],
            'date': civil_day(date), 'amount': amount, 'currencyCode': subscription['currencyCode'],
            'kind': kind, 'paymentMethod': subscription['paymentMethod'],
        })
    payments[0]['billingDate'] = reviewed_day
    # Only seed fresh simulator containers and temporary macOS ledgers.
    with ledger.open('x', encoding='utf-8') as fixture:
        json.dump({'version': 5, 'subscriptions': subscriptions, 'payments': payments,
                   'billingReviews': billing_reviews, 'lifecycleEvents': lifecycle_events,
                   'budgets': {'CNY': 360, 'USD': 120}}, fixture, ensure_ascii=False)
    return reviewed['id']


def simctl(*arguments, timeout, env=None):
    return subprocess.run(
        ['xcrun', 'simctl', *arguments], check=True, text=True, capture_output=True, timeout=timeout, env=env,
    ).stdout


def error_detail(error):
    output = error.stderr or error.stdout or str(error)
    if isinstance(output, bytes):
        output = output.decode(errors='replace')
    return output.strip()[-600:]


def retry_simctl(*arguments, budget, attempt_timeout):
    deadline = time.monotonic() + budget
    remaining = budget
    last_error = None
    while remaining > 0:
        try:
            return simctl(*arguments, timeout=min(attempt_timeout, remaining))
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
            last_error = error
            remaining = deadline - time.monotonic()
            if remaining > 0:
                print(f'Retrying {arguments[0]}: {error_detail(error)}')
                time.sleep(min(8, remaining))
                remaining = deadline - time.monotonic()
    detail = error_detail(last_error) if last_error else 'retry budget expired'
    raise RuntimeError(f'{arguments[0]} did not succeed: {detail}') from last_error


def select_device(family):
    devices = json.loads(simctl('list', '-j', 'devices', 'available', timeout=180))['devices']
    runtimes = sorted(
        (runtime for runtime in devices if '.iOS-' in runtime),
        key=lambda runtime: tuple(map(int, runtime.split('.iOS-')[1].split('-'))),
        reverse=True,
    )
    for runtime in runtimes:
        candidates = [device for device in devices[runtime] if device['name'].startswith(family)]
        if family == 'iPhone' and candidates:
            return next((device for device in candidates if re.search(r' Pro$', device['name'])), candidates[0])
        wide_ipad = next((device for device in candidates if '13-inch' in device['name']), None)
        if wide_ipad:
            return wide_ipad
    raise RuntimeError(f'No available {"13-inch iPad" if family == "iPad" else family} simulator')


def read_marker(marker):
    try:
        return json.loads(marker.read_text(encoding='utf-8'))
    except (FileNotFoundError, json.JSONDecodeError):
        return None


def route_matches(actual, expected):
    return isinstance(actual, dict) and all(actual.get(key) == value for key, value in expected.items())


def wait_for_route(marker, expected, *, process=None, timeout=60, reopen=None):
    started = time.monotonic()
    deadline = started + timeout
    while time.monotonic() < deadline:
        actual = read_marker(marker)
        if process is not None and process.poll() is not None:
            raise RuntimeError(f'SubLedger exited with status {process.returncode} before presenting {expected}')
        if route_matches(actual, expected):
            print(f'Verified view {actual}')
            return actual
        if reopen is not None and time.monotonic() - started >= 8:
            reopen()
            reopen = None
        time.sleep(0.25)
    raise RuntimeError(f'Expected view {expected}, received {read_marker(marker)}')


def smoke_routes(subscription_id, detail_presentation):
    return [
        ('', [], {'route': 'finance'}),
        ('-cards', ['--cards-smoke'], {'route': 'deck', 'presentation': detail_presentation}),
        ('-detail', ['--detail-smoke'], {
            'route': 'detail', 'presentation': detail_presentation, 'subscriptionID': subscription_id,
        }),
        ('-lifecycle', ['--lifecycle-smoke'], {'route': 'lifecycle', 'subscriptionID': subscription_id}),
        ('-appearance', ['--appearance-smoke'], {'route': 'appearance', 'subscriptionID': subscription_id}),
        ('-actions', ['--actions-smoke'], {'route': 'actions'}),
        ('-bills', ['--bills-smoke'], {'route': 'bills'}),
        ('-backup', ['--backup-smoke'], {'route': 'backup'}),
    ]


def localization_launch_arguments(language):
    if language == 'zh-Hans':
        # Exercise the app's language override with the same US region and ledger as the English run.
        return ['-AppleLanguages', '(en)', '-AppleLocale', 'en_US', '-ledgerLanguage', language]
    locale = 'ar_SA' if language == 'ar' else 'en_US'
    return ['-AppleLanguages', f'({language})', '-AppleLocale', locale]


def localized_expectations(route, language, pid=None):
    finance_title = {'ar': 'نظرة مالية عامة', 'en': 'Financial overview', 'zh-Hans': '财务概览'}[language]
    expected = {**route, 'language': language, 'direction': 'rtl' if language == 'ar' else 'ltr',
                'financeTitle': finance_title}
    if pid is not None:
        expected['pid'] = str(pid)
    return expected


def launch_simulator_route(device, bundle_id, arguments, expected, language, marker):
    marker.unlink(missing_ok=True)
    budget = 300 if expected['route'] == 'finance' else 120
    launch = retry_simctl('launch', '--terminate-running-process', device, bundle_id, '--verify-smoke',
                          *arguments, *localization_launch_arguments(language), budget=budget, attempt_timeout=120).strip()
    print(launch)
    pid = launch.rsplit(': ', 1)[-1]
    if not pid.isdecimal():
        raise RuntimeError(f'Could not read the launched app PID: {launch}')
    localized = localized_expectations(expected, language, pid)
    wait_for_route(marker, localized)
    return localized


def simulator_process_running(device, app, pid):
    # CoreSimulator launches real host processes. Check the app's PID and installed path
    # before starting a second process on a potentially busy simulator.
    try:
        status = subprocess.run(['/bin/ps', '-ww', '-p', pid, '-o', 'command='],
                                capture_output=True, text=True, timeout=8)
        executable = f'/{app.name}/{app.stem}'
        prefix, match, arguments = status.stdout.strip().partition(executable)
        installed_apps = f'/Devices/{device}/data/Containers/Bundle/Application/'
        if (status.returncode == 0 and match and prefix.startswith('/') and installed_apps in prefix
                and (not arguments or arguments[0].isspace())):
            return True
    except (OSError, subprocess.TimeoutExpired):
        pass

    processes = retry_simctl('spawn', device, 'launchctl', 'list', budget=75, attempt_timeout=45)
    return any(parts and parts[0] == pid for parts in (line.split() for line in processes.splitlines()))


def validate_png(screenshot):
    with screenshot.open('rb') as image:
        header = image.read(24)
        image.seek(-12, os.SEEK_END)
        terminator = image.read(12)
    if len(header) != 24 or header[:8] != b'\x89PNG\r\n\x1a\n' or header[12:16] != b'IHDR':
        raise RuntimeError(f'Simulator did not produce a PNG screenshot: {screenshot}')
    if terminator != b'\x00\x00\x00\x00IEND\xaeB\x60\x82':
        raise RuntimeError(f'Simulator wrote an incomplete screenshot: {screenshot}')
    width, height = struct.unpack('>II', header[16:24])
    if min(width, height) < 400:
        raise RuntimeError(f'Simulator screenshot has unexpected dimensions: {width} × {height}')


def screenshot_luminance(screenshot, sample):
    sample.unlink(missing_ok=True)
    subprocess.run(['/usr/bin/sips', '--resampleHeightWidth', '48', '48', '-s', 'format', 'bmp',
                    str(screenshot), '--out', str(sample)], check=True, capture_output=True, text=True, timeout=15)
    bitmap = sample.read_bytes()
    if len(bitmap) < 54 or bitmap[:2] != b'BM':
        raise RuntimeError('Could not sample the captured PNG')
    offset, = struct.unpack_from('<I', bitmap, 10)
    width, height, planes, bits, compression = struct.unpack_from('<iiHHI', bitmap, 18)
    if width != 48 or abs(height) != 48 or planes != 1 or bits not in (24, 32) or compression not in (0, 3):
        raise RuntimeError('Unexpected format for the screenshot sample')
    pixel_bytes = bits // 8
    row_bytes = (width * pixel_bytes + 3) & ~3
    if offset < 54 or offset + row_bytes * abs(height) > len(bitmap):
        raise RuntimeError('Incomplete screenshot sample')
    rows = []
    # BMP uses bottom-up rows when its signed height is positive.
    scanlines = range(height - 1, -1, -1) if height > 0 else range(-height)
    for row in scanlines:
        shades = []
        for column in range(width):
            position = offset + row * row_bytes + column * pixel_bytes
            blue, green, red = bitmap[position:position + 3]
            shades.append((red * 21 + green * 72 + blue * 7) // 100)
        rows.append(shades)
    return rows


def verify_screenshot_content(screenshot, sample, appearance, *, sample_card_gutters=False):
    # Keep Simulator's status bars outside the sampled region. A valid PNG can still be a blank frame.
    rows = screenshot_luminance(screenshot, sample)
    shades = [shade for row in rows[7:41] for shade in row[3:45]]
    median = sorted(shades)[len(shades) // 2]
    variation = sum(abs(value - median) >= 12 for value in shades) / len(shades)
    if variation < 0.02:
        raise RuntimeError(f'Simulator captured a blank or nearly uniform frame ({variation:.1%} content variation)')
    if sample_card_gutters:
        # A stack or a large summary card can be dark even in light mode.
        # Only the appearance check uses the exposed canvas. Check the whole center for blank frames.
        gutter_shades = sorted(row[column] for row in rows[7:41] for column in (0, 1, 46, 47))
        median = gutter_shades[len(gutter_shades) // 2]
    if (appearance == 'dark' and median >= 150) or (appearance == 'light' and median < 150):
        raise RuntimeError(f'The rendered frame did not match {appearance} appearance (median luminance {median})')
    return median, variation


def verify_expanded_search(screenshot, collapsed):
    with tempfile.TemporaryDirectory(dir=screenshot.parent) as directory:
        sample = Path(directory) / 'header.bmp'
        before = screenshot_luminance(collapsed, sample)
        after = screenshot_luminance(screenshot, sample)
    # These cells cover the wide iPad's toolbar at x=.42–.78, y=.125–.166.
    # The keyboard and status bar cannot satisfy this assertion.
    changed = sum(abs(after[y][x] - before[y][x]) >= 8 for y in range(6, 8) for x in range(20, 38))
    if changed < 3:
        raise RuntimeError(f'iPad search toolbar stayed collapsed in the captured image ({changed} changed samples)')
    print(f'Expanded search toolbar differs from collapsed baseline ({changed} changed samples)')


def capture_simulator_screenshot(device, screenshot, appearance=None, *, sample_card_gutters=False):
    # Hosted simctl can finish writing the frame and still stall during teardown.
    # Each attempt writes a fresh file and must have a complete PNG before publication.
    with tempfile.TemporaryDirectory(dir=screenshot.parent) as directory:
        candidate = Path(directory) / 'capture.png'
        for attempt in range(2):
            candidate.unlink(missing_ok=True)
            command_error = None
            try:
                simctl('io', device, 'screenshot', str(candidate), timeout=90)
            except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
                command_error = error
            try:
                validate_png(candidate)
                median, variation = verify_screenshot_content(candidate, candidate.with_suffix('.bmp'), appearance,
                                                              sample_card_gutters=sample_card_gutters)
            except (OSError, RuntimeError, subprocess.SubprocessError) as image_error:
                if attempt == 1:
                    if candidate.is_file():
                        candidate.replace(screenshot.with_stem(screenshot.stem + '-unusable'))
                    raise RuntimeError(f'Could not capture {screenshot.name}') from (command_error or image_error)
                print(f'Retrying screenshot after settling: {image_error}')
                if command_error is not None:
                    print(error_detail(command_error))
                time.sleep(3)
                continue
            if command_error is not None:
                print(f'Simulator wrote a complete screenshot despite a capture command error: {screenshot.name}')
            candidate.replace(screenshot)
            print(f'Screenshot luminance {median}, content variation {variation:.1%}')
            return


def mp4_boxes(stream, parent_end):
    while stream.tell() < parent_end:
        start = stream.tell()
        header = stream.read(8)
        if len(header) != 8:
            raise RuntimeError('Simulator recording contains an incomplete MP4 box')
        size, kind = struct.unpack('>I4s', header)
        if size == 1:
            extended_size = stream.read(8)
            if len(extended_size) != 8:
                raise RuntimeError('Simulator recording contains an incomplete extended MP4 box')
            size, = struct.unpack('>Q', extended_size)
        end = start + size if size else parent_end
        if not stream.tell() <= end <= parent_end:
            raise RuntimeError('Simulator recording contains an out-of-range MP4 box')
        yield kind, end
        stream.seek(end)


def is_portrait_video_track(stream, track_end):
    dimensions = (0, 0)
    is_video = False
    for kind, end in mp4_boxes(stream, track_end):
        if kind == b'tkhd' and end - stream.tell() >= 84:
            stream.seek(end - 8)
            dimensions = tuple(value >> 16 for value in struct.unpack('>II', stream.read(8)))
        elif kind == b'mdia':
            for media_kind, media_end in mp4_boxes(stream, end):
                if media_kind == b'hdlr' and media_end - stream.tell() >= 12:
                    is_video = stream.read(12)[8:] == b'vide'
    width, height = dimensions
    return is_video and height > width >= 400


def validate_simulator_video(path):
    types = set()
    media_bytes = 0
    duration = 0
    portrait_video = False
    with path.open('rb') as stream:
        for kind, end in mp4_boxes(stream, path.stat().st_size):
            types.add(kind)
            if kind == b'mdat':
                media_bytes += end - stream.tell()
            elif kind == b'moov':
                for movie_kind, movie_end in mp4_boxes(stream, end):
                    types.add(movie_kind)
                    if movie_kind == b'mvhd':
                        header = stream.read(min(32, movie_end - stream.tell()))
                        if len(header) >= 20 and header[0] == 0:
                            timescale, ticks = struct.unpack_from('>II', header, 12)
                        elif len(header) >= 32 and header[0] == 1:
                            timescale, ticks = struct.unpack_from('>IQ', header, 20)
                        else:
                            raise RuntimeError('Simulator recording contains an invalid movie header')
                        duration = ticks / timescale if timescale > 0 else 0
                    elif movie_kind == b'trak':
                        portrait_video |= is_portrait_video_track(stream, movie_end)
    if not {b'ftyp', b'mdat', b'moov', b'mvhd'}.issubset(types) or not portrait_video or media_bytes < 16 * 1024 or duration < 2:
        raise RuntimeError(f'Simulator recording did not contain two seconds of finalized portrait video: {duration:.2f}s')
    return duration


def assert_fixture_deletion(before, after, subscription_id):
    original_ids = [record['id'] for record in before['subscriptions']]
    actual_ids = [record['id'] for record in after['subscriptions']]
    if subscription_id not in original_ids or actual_ids != [key for key in original_ids if key != subscription_id]:
        raise RuntimeError('Deletion smoke did not remove exactly the intended fixture subscription')
    deleted_ids = [item['subscription']['id'] for item in after.get('recentlyDeleted', [])]
    if deleted_ids != [subscription_id]:
        raise RuntimeError('Deletion smoke did not retain the fixture subscription in Recently Deleted')
    if after.get('payments', []) != before['payments']:
        raise RuntimeError('Deletion smoke changed the fixture payment history')


def record_simulator_deletion(device, bundle_id, ledger, marker, subscription_id, screenshots):
    before = json.loads(ledger.read_text(encoding='utf-8'))
    marker.unlink(missing_ok=True)
    video = screenshots / 'iPhone-delete-effect-failure.mp4'
    video.unlink(missing_ok=True)
    with tempfile.TemporaryDirectory(dir=screenshots) as directory:
        recording_log = Path(directory) / 'record.log'
        with recording_log.open('w+', encoding='utf-8') as log:
            recording = subprocess.Popen(
                ['xcrun', 'simctl', 'io', device, 'recordVideo', '--codec=h264', '--force', str(video)],
                stdout=log, stderr=subprocess.STDOUT, start_new_session=True,
            )
            try:
                deadline = time.monotonic() + 25
                while time.monotonic() < deadline and recording.poll() is None:
                    if ('Recording started' in recording_log.read_text(encoding='utf-8', errors='replace')
                            or (video.is_file() and video.stat().st_size >= 2048)):
                        break
                    time.sleep(0.2)
                else:
                    raise RuntimeError('Simulator video recording did not receive its first frame before launch')
                # The seeded deletion can write once. Never retry this mutating launch.
                environment = dict(os.environ, SIMCTL_CHILD_SUBLEDGER_SMOKE_DELETION='1')
                launch = simctl('launch', '--terminate-running-process', device, bundle_id, '--verify-smoke',
                                '--delete-effect-smoke', *localization_launch_arguments('en'),
                                timeout=90, env=environment).strip()
                print(launch)
                pid = launch.rsplit(': ', 1)[-1]
                if not pid.isdecimal():
                    raise RuntimeError(f'Could not read the deletion smoke app PID: {launch}')
                route = {'route': 'delete-effect', 'subscriptionID': subscription_id}
                wait_for_route(marker, localized_expectations(route, 'en', pid), timeout=90)
                time.sleep(0.75)
                assert_fixture_deletion(before, json.loads(ledger.read_text(encoding='utf-8')), subscription_id)
                if recording.poll() is not None:
                    raise RuntimeError('Simulator video recording stopped before the end of the deletion')
            except (OSError, RuntimeError, ValueError, subprocess.SubprocessError):
                try:
                    assert_fixture_deletion(before, json.loads(ledger.read_text(encoding='utf-8')), subscription_id)
                except (OSError, RuntimeError, ValueError) as error:
                    print(f'Deletion fixture at failure: {error}')
                else:
                    print('Deletion fixture was stored correctly before the smoke failure.')
                raise
            finally:
                if recording.poll() is None:
                    try:
                        os.killpg(recording.pid, signal.SIGINT)
                    except ProcessLookupError:
                        pass
                    try:
                        recording.wait(timeout=55)
                    except subprocess.TimeoutExpired:
                        recording.kill()
                        recording.wait(timeout=5)
                        print('The video encoder command stalled after stopping. Checking the recorded MP4.')
                log.seek(0)
                output = log.read()[-2500:].strip()
                if output:
                    print(output)
    duration = validate_simulator_video(video)
    video.replace(screenshots / 'iPhone-delete-effect.mp4')
    # These frames are rendered directly from the seeded card in the simulator.
    # Keep them distinct from the real-time simctl recording.
    samples = marker.parent / 'SubLedger-dissolve'
    with zipfile.ZipFile(screenshots / 'iPhone-dissolve-frames.zip', 'w') as archive:
        for index in range(79):
            frame = samples / f'{index:03d}.jpg'
            data = frame.read_bytes()
            if not data.startswith(b'\xff\xd8') or not data.endswith(b'\xff\xd9'):
                raise RuntimeError(f'Invalid dissolve sample {frame.name}')
            archive.writestr(frame.name, data)
    print(f'Captured {duration:.2f}s of iPhone deletion. Verified Recently Deleted and unchanged payments.')


def simulator_smoke(app, bundle_id, family, screenshots):
    selected = select_device(family)
    device = selected['udid']
    print(f'Preparing {selected["name"]} ({device})')
    if selected['state'] == 'Shutdown':
        simctl('boot', device, timeout=120)

    # System-app migration on hosted runners can outlast the boot status wait.
    try:
        simctl('bootstatus', device, timeout=300)
    except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
        print(f'Boot status did not finish. Continuing with an actual app install: {error_detail(error)}')

    retry_simctl('install', device, str(app), budget=420, attempt_timeout=180)
    container = Path(retry_simctl('get_app_container', device, bundle_id, 'data',
                                 budget=180, attempt_timeout=60).strip())
    if not container.is_absolute() or not container.is_dir():
        raise RuntimeError('Simulator did not return an app data container')
    ledger = container / 'Library' / 'Application Support' / 'SubLedger' / 'ledger.json'
    language = 'ar' if family == 'iPad' else 'en'
    subscription_id = seed_ledger(ledger, language)
    marker = container / 'Library' / 'Caches' / MARKER_NAME
    screenshots.mkdir(parents=True, exist_ok=True)

    presentation = 'fullScreen' if family == 'iPhone' else 'inspector'
    routes = smoke_routes(subscription_id, presentation)
    calendar = ('-calendar-launch', ['-ledgerLaunchPage', 'calendar'], {'route': 'calendar'})
    dark_routes = {'detail', 'appearance'}
    if family == 'iPhone':
        payment_date = (datetime.date.today() - datetime.timedelta(days=7)).isoformat()
        routes[1:1] = [
            calendar,
            ('-calendar-payment', ['--calendar-payment-smoke', '-calendarPaymentSmokeDate', payment_date],
             {'route': 'calendar-payment', 'presentation': 'editor', 'date': payment_date}),
            ('-analytics', ['--analytics-smoke'], {'route': 'analytics'}),
        ]
        cards = next(route for route in routes if route[2]['route'] == 'deck')
        routes.insert(routes.index(cards) + 1, ('-cards-dark', cards[1], cards[2]))
        # Replay the same five light-mode screens, then switch back before the deletion recording.
        chinese = {'': 'overview', '-cards': 'cards', '-calendar-launch': 'calendar',
                   '-analytics': 'analytics', '-detail': 'detail'}
        routes[-1:-1] = [(f'-zh-{chinese[suffix]}', arguments, expected)
                         for suffix, arguments, expected in routes if suffix in chinese]
        routes.insert(-1, ('-settings', ['--settings-smoke', '-ledgerAppearance', 'dark'], {'route': 'settings'}))
    else:
        first_routes = {'finance', 'deck'}
        routes = ([route for route in routes if route[2]['route'] in first_routes]
                  + [route for route in routes if route[2]['route'] in dark_routes]
                  + [route for route in routes if route[2]['route'] not in first_routes | dark_routes])
        routes.append(calendar)
        routes.insert(2, ('-deck-search', ['-ledgerLaunchPage', 'subscriptions', '--deck-search-smoke'],
                          {'route': 'deck-search', 'presentation': 'expanded'}))
    current_appearance = None
    for suffix, arguments, expected in routes:
        route = expected['route']
        capture_language = 'zh-Hans' if suffix.startswith('-zh-') else language
        original_fixture = ledger.read_bytes() if route in ('calendar', 'calendar-payment', 'analytics') else None
        settings_override = family == 'iPhone' and route == 'settings'
        uses_dark_system = suffix == '-cards-dark' or (family == 'iPad' and route in dark_routes)
        appearance = 'dark' if uses_dark_system else 'light'
        if appearance != current_appearance:
            retry_simctl('ui', device, 'appearance', appearance, budget=50, attempt_timeout=20)
            current_appearance = appearance
        # A light Simulator proves the Settings capture comes from the app's own dark preference.
        captured_appearance = 'dark' if settings_override else appearance
        sample_card_gutters = family == 'iPhone' and route in ('deck', 'finance', 'analytics')
        print(f'Launching SubLedger on {selected["name"]} for {route} with {capture_language}'
              f' in {captured_appearance} appearance')
        screenshot = screenshots / f'{family}{suffix}.png'
        for attempt in range(2):
            screenshot.unlink(missing_ok=True)
            try:
                visible = launch_simulator_route(device, bundle_id, arguments, expected, capture_language, marker)
                time.sleep(1)
                capture_simulator_screenshot(device, screenshot, captured_appearance,
                                             sample_card_gutters=sample_card_gutters)
                if route == 'deck-search':
                    verify_expanded_search(screenshot, screenshots / 'iPad-cards.png')
                if not simulator_process_running(device, app, visible['pid']):
                    raise RuntimeError(f'SubLedger stopped after launch on {selected["name"]}')
                if not route_matches(read_marker(marker), visible):
                    raise RuntimeError(f'SubLedger left {visible} during screenshot capture')
            except (OSError, RuntimeError, subprocess.SubprocessError) as error:
                if original_fixture is not None and ledger.read_bytes() != original_fixture:
                    raise RuntimeError(f'Opening {route} changed the fixture ledger') from error
                if not attempt:
                    print(f'Relaunching {route} once after capture or route failure: {error}')
                    continue
                diagnostic = screenshot.with_stem(screenshot.stem + '-failure')
                if screenshot.exists():
                    screenshot.replace(diagnostic)
                elif not screenshot.with_stem(screenshot.stem + '-unusable').exists():
                    try:
                        simctl('io', device, 'screenshot', str(diagnostic), timeout=45)
                    except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as capture_error:
                        print(f'Could not capture failed route: {error_detail(capture_error)}')
                raise
            else:
                screenshot.with_stem(screenshot.stem + '-unusable').unlink(missing_ok=True)
                break
        if original_fixture is not None and ledger.read_bytes() != original_fixture:
            raise RuntimeError(f'Opening {route} changed the fixture ledger')
        print(f'Captured {screenshot.name} on {selected["name"]}')
    if family == 'iPhone':
        record_simulator_deletion(device, bundle_id, ledger, marker, subscription_id, screenshots)


def find_macos_smoke_process(executable, session_argument):
    listing = subprocess.run(['/bin/ps', '-axww', '-o', 'pid=', '-o', 'command='], check=True,
                             text=True, capture_output=True, timeout=8).stdout
    prefix = str(executable) + ' '
    for line in listing.splitlines():
        parts = line.strip().split(maxsplit=1)
        if len(parts) == 2 and parts[1].startswith(prefix) and session_argument in parts[1].split():
            return int(parts[0])
    return None


def macos_smoke(app):
    app = app.resolve()
    with (app / 'Contents' / 'Info.plist').open('rb') as info:
        metadata = plistlib.load(info)
    if 'MacOSX' not in metadata.get('CFBundleSupportedPlatforms', []):
        raise RuntimeError('SubLedger did not build as a native macOS application')
    expected_languages = {'zh-Hans', 'zh-Hant', 'en', 'es', 'fr', 'de', 'pt-BR', 'ja', 'ko', 'ar', 'hi', 'id', 'ru'}
    bundled_languages = {path.parent.stem for path in (app / 'Contents' / 'Resources').glob('*.lproj/Localizable.strings')}
    if bundled_languages != expected_languages:
        raise RuntimeError(f'Unexpected macOS language resources: {bundled_languages}')
    executable = app / 'Contents' / 'MacOS' / metadata['CFBundleExecutable']

    with tempfile.TemporaryDirectory(prefix='subledger-macos-smoke-') as temp:
        scratch = Path(temp)
        ledger = scratch / 'ledger.json'
        subscription_id = seed_ledger(ledger)
        for _, arguments, expected in smoke_routes(subscription_id, 'inspector'):
            language = 'ar' if expected['route'] in ('deck', 'detail', 'appearance') else 'en'
            print(f'Launching SubLedger on macOS for {expected["route"]} with {language}')
            session = uuid.uuid4().hex
            session_argument = f'--smoke-session={session}'
            marker = scratch / f'{session}.json'
            stdout = scratch / f'{session}.out'
            stderr = scratch / f'{session}.err'
            command = ['/usr/bin/open', '-n', '-F', '-W', '-a', str(app), '--stdout', str(stdout), '--stderr', str(stderr),
                       '--env', f'SUBLEDGER_SMOKE_MARKER={marker}', '--env', f'SUBLEDGER_SMOKE_LEDGER={ledger}',
                       '--args', '--verify-smoke', session_argument, *arguments, '-ledgerLanguage', language]
            target = None
            with (scratch / 'launcher.log').open('w+', encoding='utf-8') as log:
                def reopen_window():
                    try:
                        if find_macos_smoke_process(executable, session_argument) is not None:
                            print('Sending a reopen event to the running macOS app')
                            subprocess.run(['/usr/bin/open', '-a', str(app)], stdout=log, stderr=subprocess.STDOUT,
                                           timeout=10, check=False)
                    except (OSError, subprocess.SubprocessError) as error:
                        print(f'Could not reopen the running app: {error}')

                with subprocess.Popen(command, stdout=log, stderr=subprocess.STDOUT) as process:
                    try:
                        proof = wait_for_route(marker, localized_expectations(expected, language), process=process,
                                               reopen=reopen_window)
                        target = int(proof['pid'])
                        os.kill(target, 0)
                    except RuntimeError:
                        log.seek(0)
                        print(log.read()[-4000:])
                        for output in (stdout, stderr):
                            if output.is_file():
                                print(output.read_text(encoding='utf-8', errors='replace')[-4000:])
                        target = find_macos_smoke_process(executable, session_argument)
                        if target is not None:
                            report = scratch / 'app-sample.txt'
                            try:
                                subprocess.run(['/usr/bin/sample', str(target), '2', '1', '-file', str(report)],
                                               capture_output=True, check=True, timeout=12)
                                print(report.read_text(encoding='utf-8', errors='replace')[:10000])
                            except (OSError, subprocess.SubprocessError) as error:
                                print(f'Could not sample the stalled process: {error}')
                        raise
                    finally:
                        if target is not None:
                            try:
                                os.kill(target, signal.SIGTERM)
                            except ProcessLookupError:
                                pass
                        if process.poll() is None:
                            try:
                                process.wait(timeout=10)
                            except subprocess.TimeoutExpired:
                                process.kill()
            # Allow Launch Services to finish unregistering an instance before requesting the next window.
            time.sleep(2)


def main():
    parser = argparse.ArgumentParser(description='Verify live SubLedger app routes.')
    platform = parser.add_subparsers(dest='platform', required=True)
    simulator = platform.add_parser('simulator')
    simulator.add_argument('app', type=Path)
    simulator.add_argument('bundle_id')
    simulator.add_argument('family', choices=('iPhone', 'iPad'))
    simulator.add_argument('screenshots', type=Path)
    macos = platform.add_parser('macos')
    macos.add_argument('app', type=Path)
    arguments = parser.parse_args()
    if arguments.platform == 'simulator':
        simulator_smoke(arguments.app, arguments.bundle_id, arguments.family, arguments.screenshots)
    else:
        macos_smoke(arguments.app)


if __name__ == '__main__':
    main()
