import os
import time
import logging
import sqlite3
from datetime import datetime

import pwnagotchi
import pwnagotchi.plugins as plugins
from pwnagotchi.ui.components import LabeledValue
from pwnagotchi.ui.view import BLACK
import pwnagotchi.ui.fonts as fonts

from flask import jsonify, render_template_string


class Health(plugins.Plugin):
    __author__ = 'B0xM4k3R fork'
    __version__ = '1.0.0'
    __name__ = 'health'
    __license__ = 'GPL3'
    __description__ = ('At-a-glance device health for headless/web-UI units: is it still capturing, '
                       'are handshakes reaching wpa-sec, and is the SD card healthy. Adds a /plugins/health '
                       'page, a /plugins/health/status JSON endpoint, and one compact line on the face.')

    # wpa-sec writes this sqlite db; we only read it. Status values are from
    # that plugin's Status enum: 0 TOUPLOAD, 1 INVALID, 2 SUCCESSFULL.
    WPA_SEC_DB = '/etc/pwnagotchi/.wpa_sec_db'
    WPA_SEC_SUCCESS = 2
    WPA_SEC_INVALID = 1
    WPA_SEC_TOUPLOAD = 0

    def __init__(self):
        self.ready = False
        self.options = dict()
        self._started = time.time()
        self._last_handshake_ts = None
        self._last_handshake_name = None
        self._session_handshakes = 0
        # latched disk warning so the log is not spammed every epoch
        self._disk_warned_level = None

    # ----- option helpers, with safe defaults -----
    def _opt(self, key, default):
        v = self.options.get(key, default)
        return default if v is None else v

    def _handshakes_dir(self):
        return self._opt('handshakes_dir', '/etc/pwnagotchi/handshakes')

    def on_loaded(self):
        logging.info("[health] plugin loaded")
        self.ready = True

    def on_handshake(self, agent, filename, access_point, client_station):
        self._last_handshake_ts = time.time()
        try:
            self._last_handshake_name = os.path.basename(filename)
        except Exception:
            self._last_handshake_name = None
        self._session_handshakes += 1

    # periodic work: the disk/SD guard runs here so it needs no thread
    def on_epoch(self, agent, epoch, epoch_data):
        try:
            self._check_disk(agent)
        except Exception as e:
            logging.debug("[health] disk check failed: %s" % e)

    # -------------------------------------------------------------------
    # data collection
    # -------------------------------------------------------------------

    def _disk(self):
        """Usage of the filesystem that holds the handshakes, plus whether
        it is writable. Returns a dict, never raises."""
        path = self._handshakes_dir()
        info = {'path': path, 'percent_used': None, 'free_mb': None,
                'total_mb': None, 'read_only': None}
        try:
            # walk up until we hit a path that exists (dir may not be made yet)
            probe = path
            while probe and not os.path.exists(probe):
                parent = os.path.dirname(probe)
                if parent == probe:
                    break
                probe = parent
            st = os.statvfs(probe)
            total = st.f_blocks * st.f_frsize
            free = st.f_bavail * st.f_frsize
            used = total - free
            info['total_mb'] = round(total / 1048576)
            info['free_mb'] = round(free / 1048576)
            info['percent_used'] = round(100 * used / total, 1) if total else None
        except Exception as e:
            logging.debug("[health] statvfs failed: %s" % e)
        info['read_only'] = self._is_read_only(path)
        return info

    def _is_read_only(self, path):
        """True if the handshakes dir cannot be written to. A full-but-rw
        card still returns False here; 'full' is the percent check's job."""
        target = path if os.path.isdir(path) else os.path.dirname(path)
        if not target or not os.path.isdir(target):
            return None
        probe = os.path.join(target, '.health-write-test')
        try:
            with open(probe, 'w') as fp:
                fp.write('ok')
            os.remove(probe)
            return False
        except OSError as e:
            import errno
            if e.errno in (errno.EROFS, errno.EACCES, errno.ENOSPC):
                return True
            return None
        except Exception:
            return None

    def _wpa_sec(self):
        """Upload counts read from wpa-sec's own sqlite db. Returns None when
        the plugin has never run (db absent) so the UI can say 'off'."""
        if not os.path.exists(self.WPA_SEC_DB):
            return None
        counts = {'uploaded': 0, 'pending': 0, 'invalid': 0}
        try:
            # read-only, and never block on a write lock held by wpa-sec
            conn = sqlite3.connect('file:%s?mode=ro' % self.WPA_SEC_DB,
                                   uri=True, timeout=2)
            try:
                conn.execute('PRAGMA query_only = ON')
                cur = conn.execute(
                    'SELECT status, COUNT(*) FROM handshakes GROUP BY status')
                for status, n in cur.fetchall():
                    if status == self.WPA_SEC_SUCCESS:
                        counts['uploaded'] = n
                    elif status == self.WPA_SEC_INVALID:
                        counts['invalid'] = n
                    elif status == self.WPA_SEC_TOUPLOAD:
                        counts['pending'] = n
            finally:
                conn.close()
        except Exception as e:
            logging.debug("[health] wpa-sec db read failed: %s" % e)
            return None
        return counts

    def _count_handshakes_on_disk(self):
        try:
            d = self._handshakes_dir()
            return sum(1 for f in os.listdir(d) if f.endswith('.pcap') or f.endswith('.pcapng'))
        except Exception:
            return None

    def _collect(self):
        now = time.time()
        idle = None if self._last_handshake_ts is None else int(now - self._last_handshake_ts)
        disk = self._disk()

        # health verdict, worst-first
        status = 'ok'
        reasons = []
        crit = int(self._opt('disk_critical', 95))
        warn = int(self._opt('disk_warn', 80))
        if disk.get('read_only') is True:
            status = 'critical'; reasons.append('storage read-only')
        elif disk.get('percent_used') is not None and disk['percent_used'] >= crit:
            status = 'critical'; reasons.append('disk %s%%' % disk['percent_used'])
        elif disk.get('percent_used') is not None and disk['percent_used'] >= warn:
            status = 'warning'; reasons.append('disk %s%%' % disk['percent_used'])

        idle_warn = int(self._opt('idle_warn_mins', 30)) * 60
        if idle is not None and idle >= idle_warn and status != 'critical':
            status = 'warning' if status == 'ok' else status
            reasons.append('no handshake %dm' % (idle // 60))

        try:
            temp = pwnagotchi.temperature()
        except Exception:
            temp = None
        try:
            mem = int(pwnagotchi.mem_usage() * 100)
        except Exception:
            mem = None
        try:
            cpu = int(pwnagotchi.cpu_load('health') * 100)
        except Exception:
            cpu = None
        try:
            up = pwnagotchi.uptime()
        except Exception:
            up = None

        return {
            'status': status,
            'reasons': reasons,
            'uptime_secs': up,
            'temp_c': temp,
            'mem_percent': mem,
            'cpu_percent': cpu,
            'last_handshake_secs_ago': idle,
            'last_handshake': self._last_handshake_name,
            'session_handshakes': self._session_handshakes,
            'handshakes_on_disk': self._count_handshakes_on_disk(),
            'wpa_sec': self._wpa_sec(),
            'disk': disk,
            'generated': datetime.now().isoformat(timespec='seconds'),
        }

    # -------------------------------------------------------------------
    # disk/SD guard
    # -------------------------------------------------------------------

    def _check_disk(self, agent):
        disk = self._disk()
        pct = disk.get('percent_used')
        ro = disk.get('read_only')
        crit = int(self._opt('disk_critical', 95))
        warn = int(self._opt('disk_warn', 80))

        level = None
        if ro is True:
            level = 'readonly'
        elif pct is not None and pct >= crit:
            level = 'critical'
        elif pct is not None and pct >= warn:
            level = 'warning'

        # only log on a change of level, so a full card doesn't spam the log
        if level != self._disk_warned_level:
            self._disk_warned_level = level
            if level == 'readonly':
                logging.error("[health] storage %s is READ-ONLY - captures cannot be saved. "
                              "The SD card is likely failing; reflash/replace it." % disk.get('path'))
            elif level == 'critical':
                logging.error("[health] storage %s is %.1f%% full (>=%d%%) - captures may stop. "
                              "Offload handshakes or enable wpa-sec upload." % (disk.get('path'), pct, crit))
            elif level == 'warning':
                logging.warning("[health] storage %s is %.1f%% full (>=%d%%)." % (disk.get('path'), pct, warn))
            elif level is None:
                logging.info("[health] storage back within limits.")

        # surface it on the face, if anything is wrong
        try:
            if level in ('critical', 'readonly'):
                agent.view().set('status', 'SD card problem! check /plugins/health')
        except Exception:
            pass

    # -------------------------------------------------------------------
    # face element
    # -------------------------------------------------------------------

    def on_ui_setup(self, ui):
        if not bool(self._opt('show_face', True)):
            return
        try:
            pos = str(self._opt('position', '0,95')).split(',')
            pos = (int(pos[0]), int(pos[1]))
        except Exception:
            pos = (0, 95)
        try:
            # label=None: the value already self-labels ('hs ...' / 'SD ...'),
            # so a separate 'health' label was both redundant and too wide for
            # the value's x-offset, which collided into "healthhs 7s".
            ui.add_element('health', LabeledValue(
                color=BLACK, label=None, value='hs …',
                position=pos,
                label_font=fonts.Bold, text_font=fonts.Small))
        except Exception as e:
            logging.debug("[health] ui setup failed: %s" % e)

    def on_ui_update(self, ui):
        if not bool(self._opt('show_face', True)):
            return
        try:
            idle = self._last_handshake_ts
            if idle is None:
                shake = 'none yet'
            else:
                secs = int(time.time() - idle)
                shake = '%dm' % (secs // 60) if secs >= 60 else '%ds' % secs
            disk = self._disk()
            pct = disk.get('percent_used')
            if disk.get('read_only') is True:
                txt = 'SD RO!'
            elif pct is not None and pct >= int(self._opt('disk_critical', 95)):
                txt = 'SD %d%%!' % pct
            else:
                txt = 'hs %s' % shake
            ui.set('health', txt)
        except Exception as e:
            logging.debug("[health] ui update failed: %s" % e)

    def on_unload(self, ui):
        try:
            ui.remove_element('health')
        except Exception:
            pass

    # -------------------------------------------------------------------
    # web
    # -------------------------------------------------------------------

    def on_webhook(self, path, request):
        if path == 'status' or path == 'status/':
            return jsonify(self._collect())
        if path is None or path == '/' or path == '':
            return render_template_string(TEMPLATE, **self._view_ctx())
        return 'Not found', 404

    def _view_ctx(self):
        d = self._collect()

        def human_secs(s):
            if s is None:
                return '—'
            if s < 60:
                return '%ds' % s
            if s < 3600:
                return '%dm' % (s // 60)
            if s < 86400:
                return '%dh %dm' % (s // 3600, (s % 3600) // 60)
            return '%dd %dh' % (s // 86400, (s % 86400) // 3600)

        ws = d['wpa_sec']
        return {
            'd': d,
            'status': d['status'],
            'uptime_h': human_secs(d['uptime_secs']),
            'idle_h': human_secs(d['last_handshake_secs_ago']),
            'wpa_sec': ws,
            'refresh': int(self._opt('web_refresh_secs', 10)),
        }


TEMPLATE = """
{% extends "base.html" %}
{% set active_page = "plugins" %}
{% block title %}Health{% endblock %}
{% block styles %}
    {{ super() }}
    <meta http-equiv="refresh" content="{{ refresh }}">
    <style>
        .health-banner { padding: 1rem 1.25rem; border-radius: 12px; margin-bottom: 1.5rem;
            font-family: var(--font-pixel, monospace); font-size: 1.3rem; text-align: center; }
        .health-ok { background: #16351d; color: #6ad97f; border: 1px solid #2c5f38; }
        .health-warning { background: #3a3413; color: #e6cf5a; border: 1px solid #6b5f1f; }
        .health-critical { background: #3a1616; color: #ef6b6b; border: 1px solid #6b2020; }
        .health-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr));
            gap: 1rem; margin-bottom: 1.5rem; }
        .health-card { background: var(--card-bg, #1b1b1b); border: 1px solid var(--border-color, #333);
            border-radius: 12px; padding: 1rem; text-align: center; }
        .health-card .num { font-family: var(--font-pixel, monospace); font-size: 2rem; line-height: 1;
            color: var(--accent, #6ad97f); }
        .health-card .lbl { margin-top: .4rem; font-size: .7rem; text-transform: uppercase;
            letter-spacing: .5px; color: var(--text-muted, #888); }
    </style>
{% endblock %}
{% block content %}
    <div class="plugin-page-header"><h2>Health</h2><p>Is it alive, capturing, and uploading?</p></div>

    <div class="health-banner health-{{ status }}">
        {% if status == 'ok' %}(◕‿‿◕) healthy
        {% elif status == 'warning' %}(⚠) {{ d.reasons|join(', ') }}
        {% else %}(✖) {{ d.reasons|join(', ') }}{% endif %}
    </div>

    <div class="health-grid">
        <div class="health-card"><div class="num">{{ idle_h }}</div><div class="lbl">Since last handshake</div></div>
        <div class="health-card"><div class="num">{{ d.session_handshakes }}</div><div class="lbl">This session</div></div>
        <div class="health-card"><div class="num">{{ d.handshakes_on_disk if d.handshakes_on_disk is not none else '—' }}</div><div class="lbl">On disk</div></div>
        <div class="health-card"><div class="num">{{ uptime_h }}</div><div class="lbl">Uptime</div></div>
    </div>

    <div class="health-grid">
        {% if wpa_sec is none %}
        <div class="health-card"><div class="num">off</div><div class="lbl">wpa-sec upload</div></div>
        {% else %}
        <div class="health-card"><div class="num">{{ wpa_sec.uploaded }}</div><div class="lbl">wpa-sec uploaded</div></div>
        <div class="health-card"><div class="num">{{ wpa_sec.pending }}</div><div class="lbl">pending upload</div></div>
        <div class="health-card"><div class="num">{{ wpa_sec.invalid }}</div><div class="lbl">invalid</div></div>
        {% endif %}
    </div>

    <div class="health-grid">
        <div class="health-card"><div class="num">{{ d.temp_c if d.temp_c is not none else '—' }}°C</div><div class="lbl">Temperature</div></div>
        <div class="health-card"><div class="num">{{ d.cpu_percent if d.cpu_percent is not none else '—' }}%</div><div class="lbl">CPU</div></div>
        <div class="health-card"><div class="num">{{ d.mem_percent if d.mem_percent is not none else '—' }}%</div><div class="lbl">Memory</div></div>
        <div class="health-card">
            <div class="num">{% if d.disk.read_only %}RO{% elif d.disk.percent_used is not none %}{{ d.disk.percent_used }}%{% else %}—{% endif %}</div>
            <div class="lbl">SD card{% if d.disk.free_mb is not none %} · {{ d.disk.free_mb }} MB free{% endif %}</div>
        </div>
    </div>

    <p style="color: var(--text-muted, #888); font-size: .75rem;">
        JSON: <a href="/plugins/health/status">/plugins/health/status</a> · generated {{ d.generated }}
    </p>
{% endblock %}
"""
