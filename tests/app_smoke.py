import argparse
from contextlib import contextmanager, nullcontext
import datetime
import json
import math
import os
from pathlib import Path
import signal
import struct
import subprocess
import tempfile
import time
import zipfile


MARKER_NAME = 'SubLedger-smoke.json'
FINANCE_TITLES = {
    "ar": "نظرة مالية عامة",
    "de": "Finanzübersicht",
    "en": "Financial overview",
    "es": "Resumen financiero",
    "fr": "Aperçu financier",
    "hi": "वित्तीय अवलोकन",
    "id": "Ringkasan keuangan",
    "ja": "家計の概要",
    "ko": "재무 개요",
    "pt-BR": "Visão geral financeira",
    "ru": "Финансовый обзор",
    "zh-Hans": "财务概览",
    "zh-Hant": "財務概覽"
}


def seed_ledger(ledger):
    ledger.parent.mkdir(parents=True, exist_ok=True)
    today = datetime.date.today()
    month_start = today.replace(day=1)
    months = [month_start]
    for _ in range(5):
        months.append((months[-1] - datetime.timedelta(days=1)).replace(day=1))

    # Share the same ledger across languages. Keep two charges in the coming week
    # even when the run crosses a month boundary.
    examples = [
        ('Vinyl Radio', 10.99, 'USD', 'Individual', 'entertainment', 'monthly', months[-1], False),
        ('Cirrus Drive', 2.99, 'USD', '200 GB', 'storage', 'monthly', today + datetime.timedelta(days=2), False),
        ('Field Guide', 24, 'USD', 'All courses', 'education', 'quarterly', today + datetime.timedelta(days=6), False),
        ('North Studio', 48, 'USD', 'Pro', 'productivity', 'yearly', today + datetime.timedelta(days=16), False),
        ('Daybook', 9, 'CNY', 'Standard', 'other', 'monthly', month_start, True),
    ]

    def civil_day(day):
        return {'year': day.year, 'month': day.month, 'day': day.day}

    subscriptions = []
    for index, (name, amount, currency, plan, category, cycle, renewal, archived) in enumerate(examples, 1):
        record = {
            'id': f'00000000-0000-4000-8000-{index:012d}',
            'name': name, 'amount': amount, 'currencyCode': currency,
            'category': category, 'cycle': cycle, 'status': 'active',
            'renewalDate': civil_day(renewal), 'startsOn': civil_day(months[-1]),
            'planName': plan, 'paymentMethod': 'Apple Account', 'autoRenew': True,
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
    # A USD plan with a EUR 16 quote and EUR 3 prepaid. Both card views
    # should show EUR 13 due, three days after the trial ends.
    trial = subscriptions[2]
    trial['trialEndDate'] = civil_day(today + datetime.timedelta(days=3))
    reviewed = subscriptions[0]
    reviewed_day = civil_day(month_start)
    billing_reviews = [{
        'subscriptionID': reviewed['id'], 'date': reviewed_day,
        'amount': reviewed['amount'], 'currencyCode': reviewed['currencyCode'], 'state': 'refundPending',
    }, {
        'subscriptionID': trial['id'], 'date': trial['renewalDate'],
        'amount': 16, 'currencyCode': 'EUR', 'state': 'pending',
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
    payments.append({
        'id': '00000000-0000-4000-8000-000000000112',
        'subscriptionID': trial['id'], 'subscriptionName': trial['name'], 'kind': 'paid',
        'date': civil_day(today), 'billingDate': trial['renewalDate'], 'amount': 3, 'currencyCode': 'EUR',
    })
    # Only seed a fresh simulator container.
    with ledger.open('x', encoding='utf-8') as fixture:
        json.dump({'version': 7, 'subscriptions': subscriptions, 'payments': payments,
                   'billingReviews': billing_reviews, 'lifecycleEvents': lifecycle_events,
                   'budgets': {'CNY': 360, 'USD': 120}}, fixture, ensure_ascii=False)
    return reviewed['id'], trial['id']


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


def select_iphone():
    devices = json.loads(simctl('list', '-j', 'devices', 'available', timeout=180))['devices']
    runtimes = sorted(
        (runtime for runtime in devices if '.iOS-' in runtime),
        key=lambda runtime: tuple(map(int, runtime.split('.iOS-')[1].split('-'))),
        reverse=True,
    )
    for runtime in runtimes:
        candidates = [device for device in devices[runtime] if device['name'].startswith('iPhone ')]
        if candidates:
            return next((device for device in candidates if device['name'].endswith(' Pro')), candidates[0])
    raise RuntimeError('No available iPhone simulator')


def read_marker(marker):
    try:
        return json.loads(marker.read_text(encoding='utf-8'))
    except (FileNotFoundError, json.JSONDecodeError):
        return None


def route_matches(actual, expected):
    return isinstance(actual, dict) and all(actual.get(key) == value for key, value in expected.items())


def wait_for_route(marker, expected, *, timeout=60):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        actual = read_marker(marker)
        if route_matches(actual, expected):
            print(f'Verified view {actual}')
            return actual
        time.sleep(0.25)
    raise RuntimeError(f'Expected view {expected}, received {read_marker(marker)}')


def smoke_routes(subscription_id, trial_id):
    payment_date = (datetime.date.today() - datetime.timedelta(days=7)).isoformat()
    overview = (['-ledgerLaunchPage', 'home'], {'route': 'finance'})
    calendar = (['-ledgerLaunchPage', 'calendar'], {'route': 'calendar'})
    analytics = (['--analytics-smoke'], {'route': 'analytics'})
    # Exercise the actual default destination, including the launch handoff.
    cards = ([], {'route': 'deck', 'presentation': 'fullScreen'})
    detail = (['--detail-smoke'], {'route': 'detail', 'presentation': 'fullScreen', 'subscriptionID': subscription_id})
    return [
        ('', 'en', *overview),
        ('-calendar-launch', 'en', *calendar),
        ('-calendar-payment', 'en', ['--calendar-payment-smoke', '-calendarPaymentSmokeDate', payment_date],
         {'route': 'calendar-payment', 'presentation': 'editor', 'date': payment_date}),
        ('-analytics', 'en', *analytics),
        ('-zh-annual', 'zh-Hans', [*overview[0], '--annual-smoke'], {'route': 'annual-review'}),
        ('-zh-future', 'zh-Hans', [*overview[0], '--future-smoke'], {'route': 'future'}),
        ('-zh-family', 'zh-Hans', [*overview[0], '--family-smoke'], {'route': 'family'}),
        ('-zh-quick', 'zh-Hans', [*overview[0], '--quick-smoke'], {'route': 'quick'}),
        ('-zh-shortcuts', 'zh-Hans', [*overview[0], '--shortcuts-smoke'], {'route': 'shortcuts'}),
        ('-zh-timeline', 'zh-Hans', [*calendar[0], '--calendar-timeline-smoke'],
         {'route': 'calendar', 'presentation': 'timeline'}),
        ('-ar-timeline', 'ar', [*calendar[0], '--calendar-timeline-smoke'],
         {'route': 'calendar', 'presentation': 'timeline'}),
        *((f'-large-{language}', language, [*overview[0], '--large-smoke'],
           {'route': 'finance', 'presentation': 'large'}) for language in FINANCE_TITLES),
        ('-cards', 'en', ['-cardDynamicBackgrounds', 'NO'], cards[1]),
        ('-cards-live', 'en', ['-cardDynamicBackgrounds', 'YES', '--cover-frame'], cards[1]),
        ('-cards-swipe', 'en', ['-cardDynamicBackgrounds', 'YES', '--corner-swipe-smoke'],
         {'route': 'deck', 'presentation': 'switching'}),
        ('-cards-dark', 'en', ['--launch-smoke'], cards[1]),
        ('-detail', 'en', *detail),
        ('-lifecycle', 'en', ['--lifecycle-smoke'], {'route': 'lifecycle', 'subscriptionID': subscription_id}),
        ('-appearance', 'en', ['--appearance-smoke'], {'route': 'appearance', 'subscriptionID': subscription_id}),
        ('-actions', 'en', ['--actions-smoke'], {'route': 'actions'}),
        ('-bills', 'en', ['--bills-smoke'], {'route': 'bills'}),
        ('-zh-bills', 'zh-Hans', ['--bills-smoke', '--past-bills-smoke'], {'route': 'bills'}),
        ('-zh-statement', 'zh-Hans', [*overview[0], '--statement-smoke'], {'route': 'statement'}),
        ('-ar-statement', 'ar', [*overview[0], '--statement-smoke'], {'route': 'statement'}),
        ('-zh-compare', 'zh-Hans', [*overview[0], '--statement-smoke', '--compare-smoke'],
         {'route': 'compare'}),
        ('-ar-compare', 'ar', [*overview[0], '--statement-smoke', '--compare-smoke', '--compare-detail-smoke'],
         {'route': 'compare', 'presentation': 'expanded'}),
        ('-zh-pdf', 'zh-Hans', [*overview[0], '--statement-smoke', '--statement-pdf-smoke'], {'route': 'statement-pdf'}),
        ('-statement-entry', 'en', [*overview[0], '--statement-smoke', '--statement-entry-smoke'],
         {'route': 'statement-entry'}),
        ('-zh-original', 'zh-Hans', [*overview[0], '--statement-smoke', '--original-smoke'],
         {'route': 'refund-origin'}),
        ('-zh-refund', 'zh-Hans', [*overview[0], '--statement-smoke', '--refund-smoke'],
         {'route': 'linked-refund'}),
        ('-ar-refund', 'ar', [*overview[0], '--statement-smoke', '--refund-smoke'],
         {'route': 'linked-refund'}),
        ('-zh-service', 'zh-Hans', [*overview[0], '--service-smoke'],
         {'route': 'service-import', 'presentation': 'directory'}),
        ('-zh-scan', 'zh-Hans', [*overview[0], '--service-smoke', '--service-results-smoke', '--service-vision-smoke'],
         {'route': 'service-import', 'presentation': 'review'}),
        ('-zh-advisor', 'zh-Hans', [*overview[0], '--advisor-smoke'], {'route': 'advisor'}),
        ('-zh-widgets', 'zh-Hans', [*overview[0], '--feature-smoke', 'widgets', '--widgets-smoke'], {'route': 'widgets'}),
        ('-zh-cycle', 'zh-Hans', [*overview[0], '--feature-smoke', 'cycle'], {'route': 'cycle'}),
        ('-zh-rates', 'zh-Hans', [*overview[0], '--feature-smoke', 'rates'], {'route': 'rates'}),
        ('-zh-stages', 'zh-Hans', [*overview[0], '--feature-smoke', 'stages'], {'route': 'stages'}),
        ('-zh-cloud', 'zh-Hans', [*overview[0], '--feature-smoke', 'cloud'], {'route': 'cloud'}),
        ('-zh-batch', 'zh-Hans', [*overview[0], '--batch-smoke'], {'route': 'batch'}),
        ('-zh-plan', 'zh-Hans', [*overview[0], '--editor-smoke', '--reprice-smoke', '--price-schedule-smoke'],
         {'route': 'subscription-editor', 'presentation': 'price-schedule'}),
        ('-ar-plan', 'ar', [*overview[0], '--editor-smoke', '--reprice-smoke', '--price-schedule-smoke'],
         {'route': 'subscription-editor', 'presentation': 'price-schedule'}),
        ('-zh-adjust', 'zh-Hans', [*overview[0], '--editor-smoke', '--reprice-smoke', '--price-schedule-smoke', '--price-change-smoke'],
         {'route': 'subscription-editor', 'presentation': 'price-adjustment'}),
        ('-zh-price', 'zh-Hans', [*overview[0], '--editor-smoke', '--reprice-smoke'],
         {'route': 'subscription-editor', 'presentation': 'price'}),
        ('-zh-first', 'zh-Hans', ['--cards-smoke', '--first-card-smoke'], {'route': 'first-card'}),
        ('-zh-payment', 'zh-Hans', ['--detail-smoke', '--detail-payment-smoke'],
         {'route': 'detail-payment', 'subscriptionID': subscription_id}),
        ('-new', 'en', [*overview[0], '--editor-smoke'], {'route': 'subscription-editor', 'presentation': 'new'}),
        ('-zh-new', 'zh-Hans', [*overview[0], '--editor-smoke', '--trial-editor-smoke'],
         {'route': 'subscription-editor', 'presentation': 'trial'}),
        ('-zh-overview', 'zh-Hans', [*overview[0], '--launch-smoke'], overview[1]),
        ('-zh-spend', 'zh-Hans', [*overview[0], '--spend-smoke'],
         {'route': 'spending-orbit', 'presentation': 'plan'}),
        ('-zh-spend-category', 'zh-Hans', [*overview[0], '--spend-smoke', '--category-smoke'],
         {'route': 'spending-orbit', 'presentation': 'category'}),
        ('-spend-remaining', 'en', [*overview[0], '--spend-smoke', '--remaining-smoke'],
         {'route': 'spending-orbit', 'presentation': 'remaining'}),
        ('-zh-week', 'zh-Hans', [*overview[0], '--week-smoke'], {'route': 'renewal-map'}),
        ('-zh-week-day', 'zh-Hans', [*overview[0], '--week-smoke', '--select-day-smoke'],
         {'route': 'renewal-map', 'presentation': 'day'}),
        ('-zh-year', 'zh-Hans', [*overview[0], '--year-smoke'], {'route': 'year-orbit'}),
        ('-zh-year-preview', 'zh-Hans', [*overview[0], '--year-smoke', '--savings-orbit-smoke'],
         {'route': 'year-orbit', 'presentation': 'savings'}),
        ('-zh-calendar', 'zh-Hans', *calendar),
        ('-zh-analytics', 'zh-Hans', *analytics),
        ('-zh-savings', 'zh-Hans', ['--savings-smoke'], {'route': 'savings'}),
        ('-zh-cards', 'zh-Hans', *cards),
        ('-zh-detail', 'zh-Hans', *detail),
        ('-zh-trial', 'zh-Hans', ['--detail-smoke', '--trial-smoke'],
         {'route': 'detail', 'presentation': 'fullScreen', 'subscriptionID': trial_id}),
        ('-zh-reminders', 'zh-Hans', ['--reminders-smoke'], {'route': 'reminders'}),
        ('-ar-cards', 'ar', *cards),
        ('-ar-search', 'ar', ['-ledgerLaunchPage', 'subscriptions', '--deck-search-smoke'],
         {'route': 'deck-search', 'presentation': 'expanded'}),
        ('-settings', 'en', ['--settings-smoke', '-ledgerAppearance', 'dark'], {'route': 'settings'}),
        ('-backup', 'en', ['--backup-smoke'], {'route': 'backup'}),
    ]


def route_group(expected):
    # Screenshots that reference another frame must run on the same device.
    if expected.get('presentation') in ('large', 'timeline') or expected['route'] in {
        'annual-review', 'family', 'future', 'shortcuts', 'quick'
    }:
        return 'accessibility'
    if expected['route'] in {'deck', 'deck-search', 'detail', 'appearance', 'first-card', 'subscription-editor'}:
        return 'wallet'
    if expected['route'] in {'service-import', 'batch', 'stages', 'cloud', 'calendar', 'calendar-payment', 'lifecycle', 'bills', 'statement', 'compare',
                             'statement-pdf', 'statement-entry', 'refund-origin', 'linked-refund', 'detail-payment'}:
        return 'ledger'
    return 'overview'


def verify_capture_set(directory):
    routes = smoke_routes('subscription', 'trial')
    expected = {f'iPhone{suffix}.png' for suffix, _, _, _ in routes}
    if len(expected) != len(routes):
        raise RuntimeError('Duplicate iPhone screenshot filename')
    expected.update({'iPhone-launch-light.png', 'iPhone-launch-dark.png'})
    actual = {file.name for file in directory.glob('*.png')}
    if expected != actual:
        raise RuntimeError(f'Incorrect screenshot bundle: missing {expected - actual}, unexpected {actual - expected}')
    for filename in sorted(expected):
        validate_png(directory / filename)
    print(f'Verified {len(expected)} iPhone screenshots across {len(routes)} routes')


def localization_launch_arguments(language):
    if language not in ('ar', 'en'):
        # Exercise the app's language override with the same US region and ledger as the English run.
        return ['-AppleLanguages', '(en)', '-AppleLocale', 'en_US', '-ledgerLanguage', language]
    locale = 'ar_SA' if language == 'ar' else 'en_US'
    return ['-AppleLanguages', f'({language})', '-AppleLocale', locale]


def localized_expectations(route, language, pid=None):
    finance_title = FINANCE_TITLES[language]
    expected = {**route, 'language': language, 'direction': 'rtl' if language == 'ar' else 'ltr',
                'financeTitle': finance_title}
    if pid is not None:
        expected['pid'] = str(pid)
    return expected


def launch_simulator_route(device, bundle_id, arguments, expected, language, marker, *, cold=False):
    marker.unlink(missing_ok=True)
    budget = 300 if cold or expected['route'] == 'finance' else 120
    launch = retry_simctl('launch', '--terminate-running-process', device, bundle_id, '--verify-smoke',
                          *arguments, *localization_launch_arguments(language), budget=budget, attempt_timeout=120).strip()
    print(launch)
    pid = launch.rsplit(': ', 1)[-1]
    if not pid.isdecimal():
        raise RuntimeError(f'Could not read the launched app PID: {launch}')
    localized = localized_expectations(expected, language, pid)
    # Keep the verified view's run-time values, including the selected sector midpoint.
    return wait_for_route(marker, localized)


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


def screenshot_luminance(screenshot, sample, *, size=48):
    return screenshot_samples(screenshot, sample, size,
                              lambda r, g, b: (r * 21 + g * 72 + b * 7) // 100)


def screenshot_samples(screenshot, sample, size, pixel):
    sample.unlink(missing_ok=True)
    subprocess.run(['/usr/bin/sips', '--resampleHeightWidth', str(size), str(size), '-s', 'format', 'bmp',
                    str(screenshot), '--out', str(sample)], check=True, capture_output=True, text=True, timeout=15)
    bitmap = sample.read_bytes()
    if len(bitmap) < 54 or bitmap[:2] != b'BM':
        raise RuntimeError('Could not sample the captured PNG')
    offset, = struct.unpack_from('<I', bitmap, 10)
    width, height, planes, bits, compression = struct.unpack_from('<iiHHI', bitmap, 18)
    if width != size or abs(height) != size or planes != 1 or bits not in (24, 32) or compression not in (0, 3):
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
            shades.append(pixel(red, green, blue))
        rows.append(shades)
    return rows


def verify_statement_sky(screenshot, rtl):
    # The gold star belongs in the trailing quarter, opposite the amount.
    # A second automatic RTL reflection would put it under the digits.
    with tempfile.TemporaryDirectory() as directory:
        rows = screenshot_samples(screenshot, Path(directory) / 'statement.bmp', 320,
                                  lambda r, g, b: r > 210 and g > 165 and r - g > 9 and r - b > 40)
    left, right = (sum(sum(row[x - 14:x + 15]) for row in rows[62:128]) for x in (73, 247))
    trailing, leading = (left, right) if rtl else (right, left)
    if trailing < 8 or leading >= trailing:
        raise RuntimeError(f'Statement star missing or behind the balance: {left=} {right=} {rtl=}')
    print(f'Verified statement star opposite balance: {left=} {right=} {rtl=}')


def verify_detail_actions(rows):
    # Both seeded covers have dark edges. A face still travelling from the
    # date rail leaves one gutter too wide even after the actions appear.
    for x in (4, 43):
        if sum(row[x] < 165 for row in rows[10:16]) < 4:
            raise RuntimeError('Card detail has not yet reached its full width')
    # The route marker fires on appear, before the card finishes moving.
    # In the seeded light-mode details, the filled Edit button sits beside
    # a light secondary action. A moving card can pass the overall
    # appearance check before either action is visible.
    for row in rows[17:29]:
        primary, secondary = sorted(sum(row[start:start + 14]) / 14 for start in (6, 28))
        if secondary >= 190 and primary <= 140 and secondary - primary >= 85:
            return
    raise RuntimeError('Card detail actions are not yet visible')


def verify_date_rail(rows, direction):
    # On the light canvas the dates occupy a narrow leading rail beside the
    # dark cards. Sample across multiple cards, allowing for gaps and text.
    body = rows[14:36]
    if direction == 'rtl':
        body = [row[::-1] for row in body]
    separated = sum(sum(row[2:6]) / 4 - sum(row[13:23]) / 10 >= 65 for row in body)
    labels = sum(max(row[2:6]) - min(row[2:6]) >= 12 for row in body)
    if separated < 8 or labels < 2:
        raise RuntimeError(f'Expected a leading {direction} date rail, got {separated} inset and {labels} label rows')


def verify_widget_preview(rows):
    # The widget faces keep their night sky on a light sheet. Look for
    # three separate tiles, with a narrow first tile and a taller last one.
    spans = []
    run = []
    for row in [*rows, []]:
        dark = sum(level < 145 for level in row) / len(rows[0])
        if dark > 0.24:
            run.append(dark)
        else:
            if len(run) >= len(rows) * 0.08:
                spans.append((len(run), sorted(run)[len(run) // 2]))
            run = []
    if len(spans) != 3:
        raise RuntimeError(f'Expected three distinct widget tiles, got {spans}')
    (small, narrow), (medium, wide), (large, full) = spans
    if not (narrow < 0.58 and min(wide, full) > 0.62 and 0.7 < small / medium < 1.3 and large > medium * 1.35):
        raise RuntimeError(f'Unexpected small, medium and large widget layout: {spans}')
    print(f'Verified small, medium and large widget previews: {spans}')


def verify_screenshot_content(screenshot, sample, appearance, *, sample_card_gutters=False, detail=False,
                              launch=False, deck_direction=None):
    # Keep Simulator's status bars outside the sampled region. A valid PNG can still be a blank frame.
    rows = screenshot_luminance(screenshot, sample)
    shades = [shade for row in rows[7:41] for shade in row[3:45]]
    median = sorted(shades)[len(shades) // 2]
    variation = sum(abs(value - median) >= 12 for value in shades) / len(shades)
    # The launch mark is centered on an otherwise quiet canvas. Check both
    # directions so an overlay stuck above a valid route cannot pass as that route.
    center = sum(abs(shade - median) >= 20 for row in rows[19:29] for shade in row[14:34])
    outside = sum(abs(shade - median) >= 20 for shade in shades) - center
    if launch:
        if center < 8 or outside > 20:
            raise RuntimeError(f'Expected the centered launch mark, got {center} central and {outside} outer samples')
    elif variation < 0.02 or outside <= 20:
        raise RuntimeError(f'Simulator captured a blank or launch-only frame ({variation:.1%} content variation)')
    if sample_card_gutters:
        # A stack or a large summary card can be dark even in light mode.
        # Only the appearance check uses the exposed canvas. Check the whole center for blank frames.
        gutter_shades = sorted(row[column] for row in rows[7:41] for column in (0, 1, 46, 47))
        median = gutter_shades[len(gutter_shades) // 2]
    if (appearance == 'dark' and median >= 150) or (appearance == 'light' and median < 150):
        raise RuntimeError(f'The rendered frame did not match {appearance} appearance (median luminance {median})')
    if detail:
        verify_detail_actions(rows)
    if deck_direction and appearance == 'light':
        verify_date_rail(rows, deck_direction)
    return median, variation


def deck_cards(rows):
    # The two leading cards have dark artwork against the light canvas.
    # Detect their edges, independent of title height or status bar inset.
    spans = []
    start = None
    for y in range(64, 414):
        inside = sum(level < 175 for level in rows[y][105:425]) > 135
        if inside and start is None:
            start = y
        if not inside and start is not None:
            if y - start >= 32:
                spans.append((start, y - 1))
            start = None
    if len(spans) < 2:
        raise RuntimeError(f'Could not locate both moving cards ({spans})')

    heights = []
    for top, bottom in spans[:2]:
        heights.append(bottom - top + 1)
        # Measure the straight sides away from text and from the corner arcs.
        belt = rows[top + 14:bottom - 13]
        edges = [x for x in range(54, 474) if sum(row[x] < 175 for row in belt) > len(belt) / 2]
        if not edges or edges[-1] - edges[0] < 310:
            raise RuntimeError(f'Missing sides for card at rows {top} to {bottom}')
        for x, dx in ((edges[0], 1), (edges[-1], -1)):
            for y, dy in ((top, 1), (bottom, -1)):
                # Inside the rectangular bounds but outside the actual 22 pt
                # curve, a square corner would cover the canvas with artwork.
                corner = sum(rows[y + dy * j][x + dx * i] for i in range(3, 7) for j in (1, 2)) / 8
                if corner < 180:
                    raise RuntimeError(f'Square card corner at ({x}, {y}), luminance {corner:.1f}')
    return heights


def verify_swipe_corners(screenshot, baseline):
    with tempfile.TemporaryDirectory(dir=screenshot.parent) as folder:
        sample = Path(folder) / 'corners.bmp'
        full, strip = deck_cards(screenshot_luminance(baseline, sample, size=480))
        moving = deck_cards(screenshot_luminance(screenshot, sample, size=480))
    if not all(strip + 4 < h < full - 4 for h in moving):
        raise RuntimeError(f'Expected cards in mid-transition, got {moving} vs resting {[full, strip]}')
    print(f'All eight corners clear mid-swipe, heights {moving} vs resting {[full, strip]}')


def verify_focused_cover(screenshot, baseline):
    # Compare the same deck with motion disabled and with its real animation
    # held at the ring's left turn. Ignore the status bar and the bottom tabs.
    with tempfile.TemporaryDirectory(dir=screenshot.parent) as directory:
        sample = Path(directory) / 'cover.bmp'
        still = screenshot_luminance(baseline, sample)
        live = screenshot_luminance(screenshot, sample)
    def changed(rows):
        return sum(abs(still[y][x] - live[y][x]) >= 7 for y in rows for x in range(10, 46))
    focused, other = changed(range(12, 23)), changed(range(24, 37))
    if focused < 3 or other > 5:
        raise RuntimeError(f'Unexpected cover changes with {focused} focused samples and {other} on folded cards')
    print(f'Cover motion verified on {focused} focused samples with {other} on folded cards')


def verify_orbit_beacon(rows, turn):
    # In the light category capture, locate the dark sky panel independently
    # of the height of the sheet header. Its dial diameter is 80% of its height.
    size = len(rows)
    sky = [y for y in range(size // 7, size * 3 // 5)
           if sum(level < 105 for level in rows[y]) > size * 0.54]
    if not sky or not (size * 0.24 < len(sky) < size * 0.44 and 0.05 < turn <= 0.5):
        raise RuntimeError(f'Could not locate Spending orbit ({len(sky)} dark rows, turn {turn})')
    angle = 2 * math.pi * turn
    radius = (sky[-1] - sky[0] + 1) * 0.4
    # Correct the square resample using the sky card's 1.2 aspect ratio
    # and the narrow, even canvas gutters on either side.
    panel_width = sum(level < 140 for level in rows[sky[0] + 5])
    x = int(size / 2 + panel_width / 3 * math.sin(angle))
    y = int((sky[0] + sky[-1] + 1) / 2 - radius * math.cos(angle))
    brightest = max(max(row[x-6:x+7]) for row in rows[y-5:y+6])
    if brightest < 232:
        raise RuntimeError(f'Spending star missed its selected sector ({x}, {y}), luminance {brightest}')
    print(f'Spending star reached selected sector at {turn:.3f} turns, luminance {brightest}')


def verify_expanded_search(screenshot, collapsed):
    with tempfile.TemporaryDirectory(dir=screenshot.parent) as directory:
        sample = Path(directory) / 'header.bmp'
        before = screenshot_luminance(collapsed, sample)
        after = screenshot_luminance(screenshot, sample)
    # The expanded field replaces the monthly forecast below the title.
    # Keep the changing card stack, keyboard and status bar out of the sample.
    changed = sum(abs(after[y][x] - before[y][x]) >= 8 for y in range(6, 10) for x in range(3, 45))
    if changed < 8:
        raise RuntimeError(f'iPhone search toolbar stayed collapsed in the captured image ({changed} changed samples)')
    print(f'Expanded search toolbar differs from collapsed baseline ({changed} changed samples)')


def capture_simulator_screenshot(device, screenshot, appearance=None, *, sample_card_gutters=False, detail=False,
                                 launch=False, deck_direction=None, search_baseline=None):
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
                                                              sample_card_gutters=sample_card_gutters,
                                                              detail=detail, launch=launch,
                                                              deck_direction=deck_direction)
                # On a cold keyboard launch the SwiftUI field can be laid out
                # while the compositor still shows the collapsed toolbar.
                # Recheck the same process before another cold launch. A
                # permanently collapsed toolbar must fail both attempts.
                if search_baseline is not None:
                    verify_expanded_search(candidate, search_baseline)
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
            # Launch stills and their destination screens have separate file
            # names. Retire only this frame's diagnostic after a verified retry.
            screenshot.with_stem(screenshot.stem + '-unusable').unlink(missing_ok=True)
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


def validate_simulator_video(path, *, minimum_duration=2):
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
    if (not {b'ftyp', b'mdat', b'moov', b'mvhd'}.issubset(types) or not portrait_video
            or media_bytes < 16 * 1024 or duration < minimum_duration):
        raise RuntimeError(f'Expected at least {minimum_duration}s of finalized portrait video, got {duration:.2f}s')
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


def verify_dissolve_samples(samples):
    # The debug scene centers a 360-point card on a dark 440 × 280 surface.
    # Its first frame should cover both ends of the card, even on a phone with
    # a large top inset. The middle frame should only retain the left half.
    with tempfile.TemporaryDirectory(dir=samples.parent) as directory:
        sample = Path(directory) / 'sample.bmp'
        start, middle, last = [screenshot_luminance(samples / name, sample)
                               for name in ('000.jpg', '037.jpg', '078.jpg')]

    def contrast(rows, columns, lines):
        # The backdrop changes during the effect. Measure the artwork against
        # its own frame's empty corner, including the dim sky around the rings.
        background = rows[0][0]
        return sum(abs(rows[y][x] - background) for y in lines for x in columns) / (len(columns) * len(lines))

    for y in (7, 24, 40):
        if contrast(start, range(8, 40), range(y - 1, y + 2)) < 10:
            raise RuntimeError(f'Card missing or clipped in the first dissolve frame at row {y}')
    # Compare each side with its own starting contrast. The name and price
    # should survive on the left while the bright planet on the right clears.
    # Exclude the center band where particles are still in flight.
    for side, columns in (('left', range(9, 19)), ('right', range(29, 39))):
        initial = contrast(start, columns, range(9, 39))
        remaining = contrast(middle, columns, range(9, 39))
        if initial < 15:
            raise RuntimeError(f'Missing {side} artwork in the first dissolve frame')
        if (side == 'left' and remaining < initial * 0.6) or (side == 'right' and remaining > initial * 0.3):
            raise RuntimeError(f'Expected right-to-left dissolve, {side} retained {remaining / initial:.0%} contrast')
    if max(map(max, last)) > 18:
        raise RuntimeError('Card still visible in the final dissolve frame')
    print('Verified full card bounds, right-to-left dissolve and clear final frame.')


@contextmanager
def simulator_recording(device, video):
    video.unlink(missing_ok=True)
    with tempfile.TemporaryDirectory(dir=video.parent) as directory:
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
                    raise RuntimeError('Simulator video recording did not receive its first frame')
                yield
                if recording.poll() is not None:
                    raise RuntimeError('Simulator video recording stopped before the transition finished')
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


def capture_launch(device, appearance, release, screenshots, *, record_video=False):
    # The DEBUG app holds its actual first frame until the recorder is ready.
    # Record the handoff, not SpringBoard or the variable simctl startup time.
    still = screenshots / f'iPhone-launch-{appearance}.png'
    capture_simulator_screenshot(device, still, appearance, launch=True)
    print(f'Verified {appearance} launch canvas and centered mark')
    if not record_video or appearance == 'dark':
        release.touch()
        time.sleep(2)
        return
    video = screenshots / 'iPhone-launch-failure.mp4'
    with simulator_recording(device, video):
        time.sleep(0.5)
        release.touch()
        time.sleep(2.5)
    # simctl can skip identical frames during the still and settled portions.
    duration = validate_simulator_video(video, minimum_duration=0.4)
    video.replace(screenshots / 'iPhone-launch.mp4')
    print(f'Captured {duration:.2f}s of the iPhone launch transition')


def check_simulator_deletion(device, bundle_id, ledger, marker, subscription_id, screenshots, *, record_video=False):
    before = json.loads(ledger.read_text(encoding='utf-8'))
    marker.unlink(missing_ok=True)
    video = screenshots / 'iPhone-delete-effect-failure.mp4'
    try:
        with simulator_recording(device, video) if record_video else nullcontext():
            # The seeded deletion can write once. Never retry this mutating launch.
            environment = dict(os.environ, SIMCTL_CHILD_SUBLEDGER_SMOKE_DELETION='1')
            environment['SIMCTL_CHILD_SUBLEDGER_EXPORT_FRAMES'] = '1' if record_video else '0'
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
    except (OSError, RuntimeError, ValueError, subprocess.SubprocessError):
        try:
            assert_fixture_deletion(before, json.loads(ledger.read_text(encoding='utf-8')), subscription_id)
        except (OSError, RuntimeError, ValueError) as error:
            print(f'Deletion fixture at failure: {error}')
        else:
            print('Deletion fixture was stored correctly before the smoke failure.')
        raise
    # Three static renders are enough to validate the direction without a video.
    samples = marker.parent / 'SubLedger-dissolve'
    verify_dissolve_samples(samples)
    if not record_video:
        print('Verified Recently Deleted and unchanged payments without recording.')
        return
    duration = validate_simulator_video(video)
    video.replace(screenshots / 'iPhone-delete-effect.mp4')
    with zipfile.ZipFile(screenshots / 'iPhone-dissolve-frames.zip', 'w') as archive:
        for index in range(79):
            frame = samples / f'{index:03d}.jpg'
            data = frame.read_bytes()
            if not data.startswith(b'\xff\xd8') or not data.endswith(b'\xff\xd9'):
                raise RuntimeError(f'Invalid dissolve sample {frame.name}')
            archive.writestr(frame.name, data)
    print(f'Captured {duration:.2f}s of iPhone deletion. Verified Recently Deleted and unchanged payments.')


def simulator_smoke(app, bundle_id, screenshots, *, record_video=False, group='all'):
    selected = select_iphone()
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
    subscription_id, trial_id = seed_ledger(ledger)
    marker = container / 'Library' / 'Caches' / MARKER_NAME
    screenshots.mkdir(parents=True, exist_ok=True)

    # The deletion check is the only launch that may change this ledger.
    original_fixture = ledger.read_bytes()
    current_appearance = None
    routes = [route for route in smoke_routes(subscription_id, trial_id)
              if group == 'all' or route_group(route[3]) == group]
    if not routes:
        raise RuntimeError(f'No routes for {group}')
    print(f'Running {len(routes)} routes in {group}')
    for position, (suffix, capture_language, arguments, expected) in enumerate(routes):
        route = expected['route']
        appearance = 'dark' if suffix == '-cards-dark' else 'light'
        if appearance != current_appearance:
            retry_simctl('ui', device, 'appearance', appearance, budget=50, attempt_timeout=20)
            current_appearance = appearance
        # A light Simulator exercises the dark default on the Chinese deck
        # and the explicit dark preference in Settings. Test system mode elsewhere.
        if suffix in ('-ar-plan', '-ar-compare', '-ar-statement', '-ar-refund', '-zh-first', '-zh-cards', '-zh-week', '-zh-year', '-zh-spend') or route == 'settings':
            captured_appearance = 'dark'
        else:
            arguments = [*arguments, '-ledgerAppearance', 'system']
            captured_appearance = appearance
        sample_card_gutters = route in ('deck', 'deck-search', 'finance', 'analytics', 'renewal-map', 'year-orbit',
                                        'spending-orbit', 'widgets', 'annual-review', 'future', 'family', 'calendar')
        print(f'Launching SubLedger on {selected["name"]} for {route} with {capture_language}'
              f' in {captured_appearance} appearance')
        screenshot = screenshots / f'iPhone{suffix}.png'
        release = marker.parent / 'SubLedger-launch-go' if '--launch-smoke' in arguments else None
        for attempt in range(2):
            screenshot.unlink(missing_ok=True)
            try:
                if release:
                    release.unlink(missing_ok=True)
                    landing = marker.parent / 'SubLedger-launch-landing'
                    landing.unlink(missing_ok=True)
                visible = launch_simulator_route(device, bundle_id, arguments, expected, capture_language, marker,
                                                 cold=position == 0)
                if '--service-vision-smoke' in arguments:
                    diagnostic = read_marker(Path(str(marker) + '.vision.json'))
                    if not diagnostic or diagnostic.get('pid') != visible.get('pid'):
                        raise RuntimeError('Missing or stale Vision diagnostic for the current launch')
                    print('Vision diagnostic', diagnostic.get('status'), diagnostic.get('detail'))
                    if diagnostic.get('status') not in ('verified', 'timeout', 'unavailable'):
                        raise RuntimeError('Unexpected result from the Vision sample')
                if suffix == '-cards-swipe':
                    time.sleep(5)
                else:
                    time.sleep(3 if route == 'detail' else 1)
                if release:
                    capture_launch(device, appearance, release, screenshots, record_video=record_video)
                    deadline = time.monotonic() + 12
                    while not landing.exists() and time.monotonic() < deadline:
                        time.sleep(0.1)
                    actual = landing.read_text() if landing.exists() else 'not completed'
                    destination = 'pin' if route == 'deck' else 'center'
                    if actual not in (destination, 'fade'):
                        raise RuntimeError(f'Launch to {route} expected {destination}, got {actual}')
                    print(f'Verified {route} launch handoff: {actual}')
                capture_simulator_screenshot(device, screenshot, captured_appearance,
                                             sample_card_gutters=sample_card_gutters, detail=route == 'detail',
                                             deck_direction=visible['direction'] if route == 'deck' else None,
                                             search_baseline=screenshots / 'iPhone-ar-cards.png' if route == 'deck-search' else None)
                if suffix == '-zh-spend-category':
                    with tempfile.TemporaryDirectory(dir=screenshots) as folder:
                        rows = screenshot_luminance(screenshot, Path(folder) / 'orbit.bmp', size=384)
                    verify_orbit_beacon(rows, float(visible['orbitTurn']))
                if route == 'widgets':
                    with tempfile.TemporaryDirectory(dir=screenshots) as folder:
                        rows = screenshot_luminance(screenshot, Path(folder) / 'widgets.bmp', size=192)
                    verify_widget_preview(rows)
                if suffix == '-cards-swipe':
                    verify_swipe_corners(screenshot, screenshots / 'iPhone-cards.png')
                if suffix == '-cards-live':
                    verify_focused_cover(screenshot, screenshots / 'iPhone-cards.png')
                if route == 'statement':
                    verify_statement_sky(screenshot, capture_language == 'ar')
                if not simulator_process_running(device, app, visible['pid']):
                    raise RuntimeError(f'SubLedger stopped after launch on {selected["name"]}')
                if not route_matches(read_marker(marker), visible):
                    raise RuntimeError(f'SubLedger left {visible} during screenshot capture')
            except (OSError, RuntimeError, subprocess.SubprocessError) as error:
                if ledger.read_bytes() != original_fixture:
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
                break
            finally:
                if release:
                    release.unlink(missing_ok=True)
        if ledger.read_bytes() != original_fixture:
            raise RuntimeError(f'Opening {route} changed the fixture ledger')
        print(f'Captured {screenshot.name} on {selected["name"]}')
    if group in ('all', 'wallet'):
        check_simulator_deletion(device, bundle_id, ledger, marker, subscription_id, screenshots, record_video=record_video)


def main():
    parser = argparse.ArgumentParser(description='Verify live SubLedger routes on an iPhone simulator.')
    parser.add_argument('app', type=Path)
    parser.add_argument('bundle_id')
    parser.add_argument('screenshots', type=Path)
    parser.add_argument('--group', choices=('all', 'ledger', 'overview', 'wallet', 'accessibility'), default='all',
                        help='Run a self-contained set of simulator routes. Defaults to the full suite.')
    parser.add_argument('--record-video', action='store_true', help='Record launch and card deletion videos')
    arguments = parser.parse_args()
    simulator_smoke(arguments.app, arguments.bundle_id, arguments.screenshots, record_video=arguments.record_video,
                    group=arguments.group)


if __name__ == '__main__':
    main()
