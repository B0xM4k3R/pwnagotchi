import os
import logging
import re
import requests
import sqlite3
from datetime import datetime
from enum import Enum
from threading import Lock
from pwnagotchi.utils import remove_whitelisted
from pwnagotchi import plugins
from pwnagotchi.ui.components import LabeledValue
from pwnagotchi.ui.view import BLACK
import pwnagotchi.ui.fonts as fonts
from flask import render_template_string, jsonify


INDEX = """
{% extends "base.html" %}
{% set active_page = "plugins" %}
{% block title %}WPA-SEC{% endblock %}

{% block styles %}
    {{ super() }}
    <style>
        .wpa-stats {
            display: grid;
            grid-template-columns: repeat(auto-fit, minmax(130px, 1fr));
            gap: 1rem;
            margin-bottom: 2rem;
        }
        .wpa-stat {
            background-color: var(--card-bg);
            border: 1px solid var(--border-color);
            border-radius: 12px;
            padding: 1rem;
            text-align: center;
        }
        .wpa-stat .num {
            font-family: var(--font-pixel);
            font-size: 2.2rem;
            line-height: 1;
            color: var(--accent);
        }
        .wpa-stat .lbl {
            margin-top: 0.4rem;
            font-size: 0.7rem;
            text-transform: uppercase;
            letter-spacing: 0.5px;
            color: var(--text-muted);
        }
        .wpa-actions form { margin: 0; width: 100%; }
        .wpa-actions .btn { width: 100%; }

        .wpa-table-wrap { overflow-x: auto; -webkit-overflow-scrolling: touch; }
        .wpa-table {
            width: 100%;
            border-collapse: collapse;
            font-size: 0.85rem;
        }
        .wpa-table th, .wpa-table td {
            text-align: left;
            padding: 0.55rem 0.7rem;
            border-bottom: 1px solid var(--border-color);
            white-space: nowrap;
        }
        .wpa-table th {
            font-size: 0.7rem;
            text-transform: uppercase;
            letter-spacing: 0.5px;
            color: var(--text-muted);
        }
        .wpa-table tr:last-child td { border-bottom: 0; }
        .wpa-table .bssid { font-family: var(--font-pixel); color: var(--text-muted); }
        .wpa-table .pwd {
            font-family: var(--font-pixel);
            color: var(--accent);
            user-select: all;
        }
        .wpa-table .pwd.none { color: var(--text-muted); opacity: 0.5; }
        .wpa-badge {
            display: inline-block;
            padding: 0.15rem 0.5rem;
            border-radius: 999px;
            font-size: 0.68rem;
            text-transform: uppercase;
            letter-spacing: 0.4px;
            border: 1px solid transparent;
        }
        .wpa-badge.cracked  { color: #1a7f37; border-color: #1a7f37; background: rgba(26,127,55,0.12); }
        .wpa-badge.uploaded { color: #0969da; border-color: #0969da; background: rgba(9,105,218,0.12); }
        .wpa-badge.pending  { color: #9a6700; border-color: #9a6700; background: rgba(154,103,0,0.12); }
        .wpa-badge.invalid  { color: #cf222e; border-color: #cf222e; background: rgba(207,34,46,0.12); }
        .wpa-empty { color: var(--text-muted); text-align: center; padding: 1.5rem 0; }
    </style>
{% endblock %}

{% block content %}
    <div class="plugin-page-header">
        <div class="header-nav"><a href="/plugins" class="btn ghost">← Plugins</a><span class="header-version">v2.2.1</span></div>
        <h2>WPA-SEC</h2>
        <p>Handshake uploads &amp; cracked results</p>
    </div>

    <div class="wpa-stats">
        <div class="wpa-stat"><div class="num">{{ to_upload }}</div><div class="lbl">To upload</div></div>
        <div class="wpa-stat"><div class="num">{{ uploaded }}</div><div class="lbl">Uploaded</div></div>
        <div class="wpa-stat"><div class="num">{{ invalid }}</div><div class="lbl">Invalid</div></div>
        <div class="wpa-stat"><div class="num">{{ cracked }}</div><div class="lbl">Cracked</div></div>
    </div>

    <div class="card">
        <div class="card-header">Upload</div>
        <div class="card-body">
            <p>Push the handshakes staged on this unit to wpa-sec now. The Pi must have internet (tethered to a sharing host, or on Wi-Fi) for this to succeed.</p>
        </div>
        <div class="card-footer wpa-actions">
            <button type="button" id="wpa-upload-btn" class="btn primary">Upload now ({{ to_upload }})</button>
        </div>
    </div>

    <div class="card">
        <div class="card-header">Your uploads</div>
        <div class="card-body">
            <p>View and manage the handshakes you have uploaded on wpa-sec.net. Your API key is sent to open your personal dashboard.</p>
        </div>
        <div class="card-footer wpa-actions">
            <form action="{{ api_url }}" method="POST" target="_blank">
                <input type="hidden" name="key" value="{{ api_key }}">
                <button type="submit" class="btn primary">View my uploads on wpa-sec.net &rarr;</button>
            </form>
        </div>
    </div>

    <div class="card">
        <div class="card-header">Captured networks ({{ rows|length }})</div>
        <div class="card-body">
            {% if rows %}
            <div class="wpa-table-wrap">
                <table class="wpa-table">
                    <thead>
                        <tr><th>Network</th><th>BSSID</th><th>Status</th><th>Password</th></tr>
                    </thead>
                    <tbody>
                        {% for row in rows %}
                        <tr>
                            <td>{{ row.ssid }}</td>
                            <td class="bssid">{{ row.bssid }}</td>
                            <td><span class="wpa-badge {{ row.badge }}">{{ row.status }}</span></td>
                            {% if row.password %}
                            <td class="pwd">{{ row.password }}</td>
                            {% else %}
                            <td class="pwd none">—</td>
                            {% endif %}
                        </tr>
                        {% endfor %}
                    </tbody>
                </table>
            </div>
            {% else %}
            <div class="wpa-empty">No handshakes captured yet.</div>
            {% endif %}
        </div>
    </div>

    <div class="plugin-footer">Built by <a href="https://github.com/dadav" target="_blank" rel="noopener">dadav</a>, edited by <a href="https://github.com/jayofelony" target="_blank" rel="noopener">jayofelony</a> &middot; UI by <a href="https://github.com/wsvdmeer" target="_blank" rel="noopener">wsvdmeer</a></div>
{% endblock %}

{% block script %}
    (function () {
        var btn = document.getElementById('wpa-upload-btn');
        if (!btn) return;
        btn.addEventListener('click', function () {
            var orig = btn.textContent;
            btn.disabled = true;
            btn.textContent = 'Uploading…';
            fetch('/plugins/wpa-sec/upload', {
                method: 'POST',
                headers: {
                    'X-Requested-With': 'XMLHttpRequest',
                    'X-CSRFToken': '{{ csrf_token() }}'
                }
            })
            .then(function (r) { return r.json(); })
            .then(function (d) {
                if (typeof showToast === 'function')
                    showToast(d.message, 4000, d.ok ? 'success' : 'error');
                setTimeout(function () { location.reload(); }, 1300);
            })
            .catch(function () {
                if (typeof showToast === 'function')
                    showToast('Upload request failed.', 4000, 'error');
                btn.disabled = false;
                btn.textContent = orig;
            });
        });
    })();
{% endblock %}
"""


class WpaSec(plugins.Plugin):
    __author__ = '33197631+dadav@users.noreply.github.com'
    __editor__ = 'jayofelony'
    __version__ = '2.2.1'
    __license__ = 'GPL3'
    __description__ = 'This plugin automatically uploads handshakes to https://wpa-sec.stanev.org'
    
    class Status(Enum):
        TOUPLOAD = 0
        INVALID = 1
        SUCCESSFULL = 2

    def __init__(self):
        self.ready = False
        self.lock = Lock()
        
        self.options = dict()
        
        self._init_db()
        
    def _init_db(self):
        db_conn = sqlite3.connect('/etc/pwnagotchi/.wpa_sec_db')
        db_conn.execute('pragma journal_mode=wal')
        with db_conn:
            db_conn.execute('''
                CREATE TABLE IF NOT EXISTS handshakes (
                    path TEXT PRIMARY KEY,
                    status INTEGER
                )
            ''')
            db_conn.execute('''
                CREATE INDEX IF NOT EXISTS idx_handshakes_status
                ON handshakes (status)
            ''')
        db_conn.close()

    def on_loaded(self):
        """
        Gets called when the plugin gets loaded
        """
        if 'api_key' not in self.options or ('api_key' in self.options and not self.options['api_key']):
            logging.error("WPA_SEC: API-KEY isn't set. Can't upload.")
            return

        if 'api_url' not in self.options or ('api_url' in self.options and not self.options['api_url']):
            logging.error("WPA_SEC: API-URL isn't set. Can't upload.")
            return

        self.skip_until_reload = set()

        self.ready = True
        logging.info("WPA_SEC: plugin loaded.")
        
    def on_handshake(self, agent, filename, access_point, client_station):
        config = agent.config()
        
        if not remove_whitelisted([filename], config['main']['whitelist']):
            return
        
        db_conn = sqlite3.connect('/etc/pwnagotchi/.wpa_sec_db')
        with db_conn:
            db_conn.execute('''
                INSERT INTO handshakes (path, status)
                VALUES (?, ?)
                ON CONFLICT(path) DO UPDATE SET status = excluded.status
                WHERE handshakes.status = ?
            ''', (filename, self.Status.TOUPLOAD.value, self.Status.INVALID.value))
        db_conn.close()

    def _handshake_dir(self):
        """The directory bettercap writes handshakes to. on_handshake/-internet
        get it from the agent's config, but the web page and the backfill have
        no agent, so fall back to the global config and finally the default."""
        try:
            import pwnagotchi
            d = pwnagotchi.config['bettercap']['handshakes']
            if d:
                return d
        except Exception:
            pass
        return '/etc/pwnagotchi/handshakes'

    def _enqueue_untracked(self, handshake_dir=None):
        """Add any capture file on disk the db has never seen, as TOUPLOAD.

        on_handshake only records handshakes captured while the plugin is
        loaded - so captures made before the api_key was set, during a reboot,
        or on a freshly reflashed unit never get tracked and are invisible to
        the uploader (the device-screen PWND count then disagrees with the web
        UI). Scanning disk before every upload / page view closes that gap.
        INSERT OR IGNORE never touches a path already in the db, so files
        already marked INVALID or SUCCESSFULL are left alone and not re-sent."""
        import glob
        if handshake_dir is None:
            handshake_dir = self._handshake_dir()
        try:
            files = glob.glob(os.path.join(handshake_dir, '*.pcap')) \
                + glob.glob(os.path.join(handshake_dir, '*.pcapng'))
        except Exception:
            return
        if not files:
            return
        try:
            db_conn = sqlite3.connect('/etc/pwnagotchi/.wpa_sec_db')
            with db_conn:
                db_conn.executemany(
                    'INSERT OR IGNORE INTO handshakes (path, status) VALUES (?, ?)',
                    [(f, self.Status.TOUPLOAD.value) for f in files])
            db_conn.close()
        except Exception:
            logging.exception("WPA_SEC: could not enqueue untracked handshakes")

    def _upload_staged(self, display=None):
        """Upload every handshake currently marked TOUPLOAD and record each
        outcome in the db. Shared by on_internet_available (automatic, with a
        display to animate) and the web UI "Upload now" button (manual, no
        display). Returns {'uploaded', 'invalid', 'errors'}. The caller must
        hold self.lock and have self.ready == True."""
        # Pick up anything captured while the plugin wasn't tracking (pre-key,
        # across a reboot, after a reflash) so nothing is silently missed.
        self._enqueue_untracked()
        uploaded = invalid = errors = 0
        db_conn = sqlite3.connect('/etc/pwnagotchi/.wpa_sec_db')
        try:
            cursor = db_conn.cursor()
            cursor.execute('SELECT path FROM handshakes WHERE status = ?', (self.Status.TOUPLOAD.value,))
            handshakes_toupload = set(row[0] for row in cursor.fetchall()) - self.skip_until_reload

            if handshakes_toupload:
                total = len(handshakes_toupload)
                logging.info("WPA_SEC: uploading %d new handshakes...", total)
                for idx, handshake in enumerate(handshakes_toupload):
                    if display is not None:
                        display.on_uploading(f"WPA-SEC ({idx + 1}/{total})")
                    logging.info("WPA_SEC: Uploading %s...", handshake)

                    try:
                        upload_response = self._upload_to_wpasec(handshake)

                        if upload_response.startswith("hcxpcapngtool"):
                            logging.info("WPA_SEC: %s successfully uploaded.", handshake)
                            new_status = self.Status.SUCCESSFULL.value
                            uploaded += 1
                        else:
                            logging.info("WPA_SEC: %s uploaded, but it was invalid.", handshake)
                            new_status = self.Status.INVALID.value
                            invalid += 1

                        cursor.execute('''
                            INSERT INTO handshakes (path, status)
                            VALUES (?, ?)
                            ON CONFLICT(path) DO UPDATE SET status = excluded.status
                        ''', (handshake, new_status))
                        db_conn.commit()

                    except requests.exceptions.RequestException:
                        logging.exception("WPA_SEC: RequestException uploading %s, skipping until reload.", handshake)
                        self.skip_until_reload.add(handshake)
                        errors += 1
                    except OSError:
                        logging.exception("WPA_SEC: OSError uploading %s, deleting from db.", handshake)
                        cursor.execute('DELETE FROM handshakes WHERE path = ?', (handshake,))
                        db_conn.commit()
                        errors += 1
                    except Exception:
                        logging.exception("WPA_SEC: Exception uploading %s.", handshake)
                        errors += 1

                if display is not None:
                    display.on_normal()

            cursor.close()
        finally:
            db_conn.close()
        return {'uploaded': uploaded, 'invalid': invalid, 'errors': errors}

    def on_internet_available(self, agent):
        """
        Called when there's internet connectivity
        """
        if not self.ready or self.lock.locked():
            return

        with self.lock:
            display = agent.view()
            
            try:
                self._upload_staged(display)
            except Exception:
                logging.exception("WPA_SEC: Exception uploading results.")

            try:
                if 'download_results' in self.options and self.options['download_results']:
                    config = agent.config()
                    handshake_dir = config['bettercap']['handshakes']
                    
                    cracked_file_path = os.path.join(handshake_dir, 'wpa-sec.cracked.potfile')

                    if os.path.exists(cracked_file_path):
                        last_check = datetime.fromtimestamp(os.path.getmtime(cracked_file_path))
                        download_interval = int(self.options.get('download_interval', 3600))
                        if last_check is not None and ((datetime.now() - last_check).seconds / download_interval) < 1:
                            return

                    self._download_from_wpasec(cracked_file_path)
                    if 'single_files' in self.options and self.options['single_files']:
                        self._write_cracked_single_files(cracked_file_path, handshake_dir)
            except Exception:
                logging.exception("WPA_SEC: Exception downloading results.")

    def _upload_to_wpasec(self, path, timeout=30):
        """
        Uploads the file to wpasec
        """
        with open(path, 'rb') as file_to_upload:
            cookie = {'key': self.options['api_key']}
            payload = {'file': file_to_upload}
            headers = {"HTTP_USER_AGENT": "Mozilla/5.0 (X11; Ubuntu; Linux x86_64; rv:15.0) Gecko/20100101 Firefox/15.0.1"}

            result = requests.post(
                self.options['api_url'],
                cookies=cookie,
                files=payload,
                headers=headers,
                timeout=timeout
            )
            result.raise_for_status()
            
            response = result.text.partition('\n')[0]

            logging.debug("WPA_SEC: Response uploading %s: %s.", path, response)

            return response

    def _download_from_wpasec(self, output, timeout=30):
        """
        Downloads the results from wpasec and saves them to output

        Output-Format: bssid, station_mac, ssid, password
        """
        api_url = self.options['api_url']
        if not api_url.endswith('/'):
            api_url = f"{api_url}/"
        api_url = f"{api_url}?api&dl=1"

        cookie = {'key': self.options['api_key']}
        headers = {"HTTP_USER_AGENT": "Mozilla/5.0 (X11; Ubuntu; Linux x86_64; rv:15.0) Gecko/20100101 Firefox/15.0.1"}

        logging.info("WPA_SEC: Downloading cracked passwords...")

        result = requests.get(api_url, cookies=cookie, headers=headers, timeout=timeout)
        result.raise_for_status()

        with open(output, 'wb') as output_file:
            output_file.write(result.content)

        logging.info("WPA_SEC: Downloaded cracked passwords.")

    def _write_cracked_single_files(self, cracked_file_path, handshake_dir):
        """
        Splits download results from wpasec into individual .pcapng.cracked files in handshake_dir

        Each .pcapng.cracked file will contain the cracked handshake password
        """
        logging.info("WPA_SEC: Writing cracked single files...")

        with open(cracked_file_path, 'r') as cracked_file:
            for line in cracked_file:
                try:
                    bssid,station_mac,ssid,password = line.split(":")
                    if password:
                        handshake_filename = re.sub(r'[^a-zA-Z0-9]', '', ssid) + '_' + bssid
                        pcap_path = os.path.join(handshake_dir, handshake_filename+'.pcapng')
                        pcap_cracked_path = os.path.join(handshake_dir, handshake_filename+'.pcapng.cracked')
                        if os.path.exists(pcap_path) and not os.path.exists(pcap_cracked_path):
                            with open(pcap_cracked_path, 'w') as f:
                                f.write(password)
                except Exception:
                    logging.exception(f"WPA_SEC: Exception writing cracked single file, parsing line {line}.")
    
        logging.info("WPA_SEC: Wrote cracked single files.")

    def on_webhook(self, path, request):
        # Manual "Upload now" trigger: POST /plugins/wpa-sec/upload from the page.
        if path == "upload" and request.method == "POST":
            if not self.ready:
                return jsonify({"ok": False, "message": "wpa-sec is not configured - set your api_key first."})
            if self.lock.locked():
                return jsonify({"ok": False, "message": "An upload is already in progress."})
            with self.lock:
                try:
                    r = self._upload_staged()
                except Exception:
                    logging.exception("WPA_SEC: manual upload failed.")
                    return jsonify({"ok": False, "message": "Upload failed - check the logs."})
            if not any(r.values()):
                msg = "Nothing staged to upload."
            elif r['errors']:
                msg = f"{r['uploaded']} uploaded, {r['invalid']} invalid, {r['errors']} failed (is the Pi online?)."
            else:
                msg = f"{r['uploaded']} uploaded, {r['invalid']} invalid."
            return jsonify({"ok": r['errors'] == 0, "message": msg})

        # Themed page: stats tiles + a per-network table + a button to wpa-sec.net.
        # Pick up any capture on disk the db never saw, so the table matches the
        # device-screen PWND count even for pre-key / post-reflash handshakes.
        try:
            self._enqueue_untracked()
        except Exception:
            logging.exception("WPA_SEC: enqueue-on-view failed")

        # Cracked passwords keyed by bssid (potfile line: bssid:station:ssid:pw).
        passwords = {}
        try:
            potfile = '/etc/pwnagotchi/handshakes/wpa-sec.cracked.potfile'
            if os.path.exists(potfile):
                with open(potfile) as f:
                    for line in f:
                        parts = line.rstrip('\n').split(':')
                        if len(parts) >= 4 and parts[3]:
                            passwords[parts[0].lower()] = parts[3]
        except Exception:
            logging.exception("WPA_SEC: could not read potfile")

        counts = {'toupload': 0, 'uploaded': 0, 'invalid': 0}
        rows = []
        try:
            db_conn = sqlite3.connect('/etc/pwnagotchi/.wpa_sec_db')
            cursor = db_conn.cursor()
            cursor.execute('SELECT path, status FROM handshakes')
            for path, status in cursor.fetchall():
                ssid, bssid = self._parse_handshake_name(path)
                password = passwords.get(bssid.lower()) if bssid else None
                # Tiles count by db status (independent of whether it's cracked).
                if status == self.Status.SUCCESSFULL.value:
                    counts['uploaded'] += 1
                elif status == self.Status.INVALID.value:
                    counts['invalid'] += 1
                else:
                    counts['toupload'] += 1
                # The table's badge shows "Cracked" when a password is known,
                # otherwise the db status.
                if password:
                    label, badge, order = 'Cracked', 'cracked', 0
                elif status == self.Status.SUCCESSFULL.value:
                    label, badge, order = 'Uploaded', 'uploaded', 1
                elif status == self.Status.INVALID.value:
                    label, badge, order = 'Invalid', 'invalid', 3
                else:
                    label, badge, order = 'Pending', 'pending', 2
                rows.append({'ssid': ssid or '(hidden)', 'bssid': bssid or '—',
                             'status': label, 'badge': badge, 'password': password,
                             '_order': order})
            cursor.close()
            db_conn.close()
        except Exception:
            logging.exception("WPA_SEC: could not read stats for web page")

        rows.sort(key=lambda r: (r['_order'], r['ssid'].lower()))
        cracked = sum(1 for r in rows if r['password'])

        return render_template_string(
            INDEX,
            to_upload=counts['toupload'],
            uploaded=counts['uploaded'],
            invalid=counts['invalid'],
            cracked=cracked,
            rows=rows,
            api_url=self.options.get('api_url', ''),
            api_key=self.options.get('api_key', ''),
        )

    @staticmethod
    def _parse_handshake_name(path):
        """Pull (ssid, bssid) out of a capture filename. bettercap names them
        '<alnum-ssid>_<12hex-bssid>.pcap[ng]'; fall back gracefully if a file
        doesn't match that shape."""
        base = os.path.basename(path)
        for ext in ('.pcapng', '.pcap'):
            if base.endswith(ext):
                base = base[:-len(ext)]
                break
        if '_' in base:
            ssid, _, bssid = base.rpartition('_')
            if re.fullmatch(r'[0-9A-Fa-f]{12}', bssid):
                return ssid, bssid
        return base, ''

    def on_ui_setup(self, ui):
        if 'show_pwd' in self.options and self.options['show_pwd'] and 'download_results' in self.options and self.options['download_results']:
            # Setup for horizontal orientation with adjustable positions
            x_position = 0  # X position for both SSID and password
            ssid_y_position = 95  # Y position for SSID
            ssid_position = (x_position, ssid_y_position)
            ui.add_element('pass', LabeledValue(color=BLACK, label='', value='', position=ssid_position,
                                                label_font=fonts.Bold, text_font=fonts.Small))

    def on_unload(self, ui):
        with ui._lock:
            ui.remove_element('pass')

    def on_ui_update(self, ui):
        if 'show_pwd' in self.options and self.options['show_pwd'] and 'download_results' in self.options and self.options['download_results']:
            file_path = '/etc/pwnagotchi/handshakes/wpa-sec.cracked.potfile'
            try:
                with open(file_path, 'r') as file:
                    # Read all lines and extract the required fields
                    lines = file.readlines()
                    if lines:  # Check if file is not empty
                        last_line = lines[-1]
                        parts = last_line.split(':')  # Split line into fields using ':' as a delimiter
                        if len(parts) >= 4:
                            result = f"{parts[2]} - {parts[3].strip()}"
                        else:
                            result = "Malformed line format"
                    else:
                        result = "File is empty"
            except FileNotFoundError:
                result = "File not found"
            except OSError as e:
                result = f"Error reading file: {e}"
            ui.set('pass', result)
