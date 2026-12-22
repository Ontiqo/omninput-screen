// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Omninput Screen on Vega OS: the resting screen (this screen's name, the PIN, its address), the computers' pictures
// side by side, the settings, and the remote and game controllers back to the computer shown. The protocol is
// odp's reference receiver in the OdpReceiver Turbo Module, as on Android TV, Apple TV and Xbox.
import React, {useCallback, useEffect, useMemo, useRef, useState} from 'react';
import {DeviceEventEmitter, Dimensions, Image, StyleSheet, Text, TextInput, View} from 'react-native';
import {
  AsyncStorage,
  useGamepadEventHandler,
  useKeplerBackHandler,
  useTVEventHandler,
} from '@amazon-devices/react-native-kepler';
import {KeplerVideoSurfaceView} from '@amazon-devices/react-native-w3cmedia';
import {OdpReceiver} from '@omninput/vega-receiver';
import {parse} from './media';
import {Picture} from './Picture';
import {padEvent, PadState, remoteUsage, restingPad} from './keys';

type Tile = {slot: number; host: string; region?: {x: number; y: number; w: number; h: number} | null};
type Item = 'rename' | 'room' | 'forget' | 'about' | 'close';
// The settings' pages (omninput-screen SCREENS.md, "The settings panel").
type Page = 'main' | 'about' | 'forget' | 'rename';

const HOLD_MS = 800;
// This screen's panel over a picture: it goes by itself, and the hint that says how to open it.
const HERE_MS = 20000;
const HINT_MS = 5000;
const DEFAULT_NAME = 'Fire TV';
const VERSION: string = require('../package.json').version;
// omninput-screen SCREENS.md's colours.
const C = {night: '#0A1016', ink: '#E9F1F5', muted: '#A3B3BD', green: '#2EE0A4', link: '#6CC9EA', card: 'rgba(18,28,37,0.82)', line: '#22303B', amber: '#F5C26B'};
// The layout is SCREENS.md's 1280 x 720; Vega lays a 1080p screen out in 960 x 540 units.
const K = Dimensions.get('window').width / 1280;
const u = (n: number) => n * K;
const hhmm = () => {
  const d = new Date();
  return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
};

function caps() {
  const {width, height} = Dimensions.get('screen');
  const uhd = Math.max(width, height) > 1920;
  const w = uhd ? 3840 : 1920;
  const h = uhd ? 2160 : 1080;
  return JSON.stringify({
    // H.264 through Media Source. HEVC is ready end to end (native/src/mux.rs makes hvcC) and Vega lists it
    // (developer.amazon.com/docs/vega/2.0/media-player.html), but in the Vega Virtual Device its frames decode and
    // show black: it goes in this list once a Fire TV stick shows it (vega/README.md).
    decode: [{codec: 'h264', max_w: w, max_h: h, max_fps: 60, hw: true}],
    display: {w: Math.round(width), h: Math.round(height), refresh: [60]},
    audio_channels: 2,
    keyboard: true,
    pointer: false,
    controllers: 4,
    // Pictures it plays side by side at once (ODP 1.5): one until a Fire TV with Vega has been measured.
    streams: 1,
  });
}

export const App = () => {
  const [name, setName] = useState(DEFAULT_NAME);
  const [pin, setPin] = useState<string | null>(null);
  const [address, setAddress] = useState('');
  const [problem, setProblem] = useState<string | null>(null);
  const [room, setRoomState] = useState(false);
  const [tiles, setTiles] = useState<Tile[]>([]);
  const [focused, setFocused] = useState(0);
  const [settings, setSettings] = useState(false);
  const [page, setPage] = useState<Page>('main');
  const [item, setItem] = useState(0);
  const [newName, setNewName] = useState('');
  const [paired, setPaired] = useState(0);
  const [clock, setClock] = useState(hhmm());
  // This screen's panel over a picture (SCREENS.md, "The panel over a picture"): the line chosen, while it is open.
  const [here, setHere] = useState<number | null>(null);
  const [hinting, setHinting] = useState(false);
  const [, redraw] = useState(0);
  const renaming = page === 'rename';

  const pictures = useRef(new Map<number, Picture>());
  const info = useRef({port: 0, fingerprint: '', paired: false});
  const held = useRef<{timer: ReturnType<typeof setTimeout> | null; fired: boolean}>({timer: null, fired: false});
  const hereTimers = useRef<{gone?: ReturnType<typeof setTimeout>; hint?: ReturnType<typeof setTimeout>; turn?: ReturnType<typeof setTimeout>}>({});
  // The remote's buttons that are down: held, a button's press comes again and again.
  const buttons = useRef(new Set<string>());
  // The keys down at the computer now.
  const down = useRef(new Set<number>());
  const pads = useRef(new Map<string, {index: number; state: PadState}>());
  const state = useRef({tiles, focused, settings, room, name, page, here});
  state.current = {tiles, focused, settings, room, name, page, here};
  const showing = tiles.length > 0;
  const back = useKeplerBackHandler();

  const announce = useCallback((n: string) => {
    const i = info.current;
    if (i.port) OdpReceiver.announce(n, i.fingerprint, i.port, i.paired);
  }, []);

  const readInfo = useCallback(() => {
    try {
      const raw = OdpReceiver.info();
      if (!raw) return;
      const v = JSON.parse(raw);
      info.current = {port: v.port, fingerprint: v.fingerprint, paired: (v.hosts || []).length > 0};
      setPaired((v.hosts || []).length);
      setName(v.name || DEFAULT_NAME);
      const ip = OdpReceiver.address();
      setAddress(ip ? `${ip}:${v.port}` : '');
      announce(v.name || DEFAULT_NAME);
    } catch {}
  }, [announce]);

  const focus = useCallback((slot: number) => {
    setFocused(slot);
    OdpReceiver.focus(slot);
    OdpReceiver.sound(slot);
  }, []);

  const setRoom = useCallback((on: boolean) => {
    setRoomState(on);
    OdpReceiver.room(on);
    AsyncStorage.setItem('room', on ? '1' : '0').catch(() => {});
  }, []);

  // The receiver's events.
  useEffect(() => {
    const said = {at: 0};
    const odp = DeviceEventEmitter.addListener('odp', (raw: string) => {
      let e: any;
      try {
        e = JSON.parse(raw);
      } catch {
        return;
      }
      switch (e.t) {
        case 'pin':
          // A line the checks read (vega/test/vvd-check.sh).
          console.log('odp pin ' + e.pin);
          setPin(e.pin || null);
          break;
        case 'paired':
          setProblem(null);
          readInfo();
          break;
        case 'renamed':
          readInfo();
          break;
        case 'problem':
          console.log('odp problem ' + e.text);
          setProblem(e.text);
          said.at = Date.now();
          setTimeout(() => {
            if (Date.now() - said.at >= 59000) setProblem(null);
          }, 60000);
          break;
        case 'started': {
          setProblem(null);
          setSettings(false);
          setHere(null);
          setHinting(true);
          clearTimeout(hereTimers.current.hint);
          hereTimers.current.hint = setTimeout(() => setHinting(false), HINT_MS);
          const slot = e.slot as number;
          if (!pictures.current.has(slot)) {
            pictures.current.set(
              slot,
              new Picture({
                delay: (us) => OdpReceiver.latency(slot, us),
                failed: () => OdpReceiver.decoderFailed(slot),
                note: (text) => OdpReceiver.note(`picture ${slot}: ${text}`),
              }),
            );
          }
          setTiles((list) => [...list.filter((t) => t.slot !== slot), {slot, host: e.host, region: e.region}]);
          focus(slot);
          // The first frame shown is a key frame.
          OdpReceiver.decoderFailed(slot);
          break;
        }
        case 'stopped': {
          const slot = e.slot as number;
          pictures.current.get(slot)?.close();
          pictures.current.delete(slot);
          if (state.current.focused === slot) {
            clearTimeout(hereTimers.current.turn);
            setHere(null);
          }
          setTiles((list) => {
            const rest = list.filter((t) => t.slot !== slot);
            if (state.current.focused === slot && rest.length) focus(rest[rest.length - 1].slot);
            return rest;
          });
          break;
        }
      }
    });
    const media = DeviceEventEmitter.addListener('media', () => {
      for (const s of parse(OdpReceiver.take())) pictures.current.get(s.slot)?.push(s);
    });

    // After the first picture of the resting screen is up: the app's first frame isn't held up by the receiver.
    const begin = setTimeout(() => {
      const started = OdpReceiver.start('', DEFAULT_NAME, caps());
      if (!started) setProblem((p) => "Couldn't start listening for computers" + (p ? ': ' + p : '.'));
      readInfo();
      AsyncStorage.getItem('room')
        .then((v: string | null) => {
          if (v === '1') setRoom(true);
        })
        .catch(() => {});
    }, 0);
    return () => {
      clearTimeout(begin);
      odp.remove();
      media.remove();
    };
  }, [focus, readInfo, setRoom]);

  // The clock on the resting screen.
  useEffect(() => {
    const t = setInterval(() => setClock(hhmm()), 15000);
    return () => clearInterval(t);
  }, []);

  // Back: Escape on the computer while a picture shows; in the settings, back to the list from a page, else closed;
  // at rest, leaves the app.
  useEffect(() => {
    const sub = back.addEventListener('backPress', () => {
      if (state.current.settings) {
        if (state.current.page === 'main') setSettings(false);
        else {
          setPage('main');
          setItem(0);
        }
        return true;
      }
      return state.current.tiles.length > 0;
    });
    return () => sub.remove();
  }, [back]);

  const items: {id: Item; label: string}[] = useMemo(
    () => [
      {id: 'rename', label: 'Rename this screen…'},
      {id: 'room', label: room ? "Stop being a meeting room's screen" : "Make this a meeting room's screen"},
      ...(paired > 0 ? [{id: 'forget' as Item, label: 'Forget the computers paired here…'}] : []),
      {id: 'about', label: 'About this screen'},
      {id: 'close', label: 'Close'},
    ],
    [room, paired],
  );
  const about = [`Name: ${name}`, `Address: ${address || 'not on a network'}`, `Omninput Screen ${VERSION}`, 'Back'];
  const lines = page === 'about' ? about : page === 'forget' ? ['Forget', 'Cancel'] : items.map((i) => i.label);

  const toMain = (id: Item) => {
    setPage('main');
    setItem(Math.max(0, items.findIndex((i) => i.id === id)));
  };

  const choose = (i: number) => {
    if (page === 'about') return toMain('about');
    if (page === 'forget') {
      if (i === 0) {
        try {
          const v = JSON.parse(OdpReceiver.info() || '{}');
          for (const h of v.hosts || []) OdpReceiver.forget(h.id);
        } catch {}
        readInfo();
        setPage('main');
        setSettings(false);
      } else toMain('forget');
      return;
    }
    const id = items[i]?.id;
    if (id === 'rename') {
      setNewName(name);
      setPage('rename');
    } else if (id === 'room') setRoom(!room);
    else if (id === 'forget') {
      setPage('forget');
      // Cancel first: forgetting can't be undone.
      setItem(1);
    } else if (id === 'about') {
      setPage('about');
      setItem(about.length - 1);
    } else setSettings(false);
  };

  const sendKey = (usage: number) => {
    OdpReceiver.key(usage, true, 0);
    OdpReceiver.key(usage, false, 0);
  };

  // This screen's panel over the picture of the computer the remote controls: its lines, and what each does.
  const timing = (): {later_ms: number; live: boolean; grouped: boolean} => {
    try {
      return {later_ms: 0, live: false, grouped: false, ...JSON.parse(OdpReceiver.timing(state.current.focused) || '{}')};
    } catch {
      return {later_ms: 0, live: false, grouped: false};
    }
  };
  type Here = {label: string; choose: () => void; turn?: (way: number) => void; goesOn?: boolean};
  const hereLines = (): Here[] => {
    const slot = state.current.focused;
    const t = timing();
    const ms = t.later_ms;
    const again = () => redraw((n) => n + 1);
    const step = () => {
      OdpReceiver.setInStep(slot, t.live);
      again();
    };
    return [
      {
        label: `◀  Sound timing: ${ms > 0 ? `${ms} ms later` : ms < 0 ? `${-ms} ms earlier` : 'normal'}  ▶`,
        choose: () => {
          OdpReceiver.setLater(slot, 0);
          again();
        },
        turn: (way) => {
          OdpReceiver.setLater(slot, timing().later_ms + way * 5);
          again();
        },
        goesOn: true,
      },
      ...(t.grouped ? [{label: `In step with other screens: ${t.live ? 'off' : 'on'}`, choose: step, turn: step}] : []),
      {
        label: `Stop showing ${state.current.tiles.find((x) => x.slot === slot)?.host ?? ''}`.trim(),
        choose: () => {
          closeHere();
          OdpReceiver.end(slot);
        },
      },
      {label: 'Close', choose: () => closeHere()},
    ];
  };
  const stay = () => {
    clearTimeout(hereTimers.current.gone);
    hereTimers.current.gone = setTimeout(() => closeHere(), HERE_MS);
  };
  const closeHere = () => {
    clearTimeout(hereTimers.current.gone);
    clearTimeout(hereTimers.current.turn);
    setHere(null);
  };
  const openHere = () => {
    if (!state.current.tiles.length || state.current.here !== null) return;
    // What is held comes up at the computer: its own let go is the panel's.
    for (const usage of down.current) OdpReceiver.key(usage, false, 0);
    down.current.clear();
    for (const p of pads.current.values()) {
      p.state = restingPad();
      OdpReceiver.pad(p.index, 0, 0, 0, 0, 0, 0, 0);
    }
    setHinting(false);
    // A meeting room: on Stop, so the next press sends the presenter away.
    setHere(state.current.room ? hereLines().length - 2 : 0);
    stay();
  };
  const hereKey = (type: string, pressed: boolean) => {
    clearTimeout(hereTimers.current.turn);
    if (!pressed) return;
    stay();
    const all = hereLines();
    const i = Math.min(state.current.here ?? 0, all.length - 1);
    if (type === 'up') setHere((i + all.length - 1) % all.length);
    else if (type === 'down') setHere((i + 1) % all.length);
    else if (type === 'left' || type === 'right') {
      const way = type === 'left' ? -1 : 1;
      all[i].turn?.(way);
      if (all[i].goesOn) {
        // Held, it goes on.
        const on = () => {
          stay();
          all[i].turn?.(way);
          hereTimers.current.turn = setTimeout(on, 100);
        };
        hereTimers.current.turn = setTimeout(on, 500);
      }
    } else if (type === 'select' || type === 'enter') all[i].choose();
    else if (type === 'back' || type === 'menu' || type === 'playpause') closeHere();
  };

  useTVEventHandler((evt) => {
    const type = evt.eventType;
    // Vega sends Menu only as it is let go: that is its press.
    const pressed = type === 'menu' ? evt.eventKeyAction === 1 : evt.eventKeyAction === 0;
    const up = type !== 'menu' && evt.eventKeyAction === 1;
    const s = state.current;
    if (up) buttons.current.delete(type);
    else if (pressed && type !== 'menu') {
      if (type === 'select' && buttons.current.has(type)) return;
      buttons.current.add(type);
    }
    if (s.settings) {
      if (renaming || !pressed) return;
      if (type === 'up') setItem((i) => (i + lines.length - 1) % lines.length);
      else if (type === 'down') setItem((i) => (i + 1) % lines.length);
      else if (type === 'select') choose(item);
      else if (type === 'playpause') setSettings(false);
      return;
    }
    if (!s.tiles.length) {
      // At rest: OK shows the PIN (held: a meeting room's screen); Down or Play/Pause opens the settings.
      if ((type === 'down' || type === 'playpause' || type === 'menu') && pressed) {
        setItem(0);
        setPage('main');
        setSettings(true);
      } else if (type === 'select' && pressed) {
        held.current.fired = false;
        held.current.timer = setTimeout(() => {
          held.current.fired = true;
          setRoom(!state.current.room);
        }, HOLD_MS);
      } else if (type === 'select' && up) {
        // (Only its own press: the one that chose Stop in the panel opens no PIN.)
        if (!held.current.timer) return;
        clearTimeout(held.current.timer);
        held.current.timer = null;
        if (!held.current.fired) OdpReceiver.pairing(true);
      }
      return;
    }
    if (s.here !== null) {
      if (pressed || up) hereKey(type, pressed);
      return;
    }
    // Several computers: OK held moves the remote to the next one (pressed, it goes as usual).
    if (type === 'select' && s.tiles.length > 1) {
      if (pressed) {
        held.current.fired = false;
        held.current.timer = setTimeout(() => {
          held.current.fired = true;
          const i = s.tiles.findIndex((t) => t.slot === s.focused);
          focus(s.tiles[(i + 1) % s.tiles.length].slot);
        }, HOLD_MS);
      } else if (up) {
        if (!held.current.timer) return;
        clearTimeout(held.current.timer);
        held.current.timer = null;
        if (!held.current.fired) sendKey(0x28);
      }
      return;
    }
    // Menu: this screen's panel. (Not Back held, as elsewhere: Vega sends Back only once it is let go, however long it
    // was held.)
    if (type === 'menu') {
      if (pressed) openHere();
      return;
    }
    const usage = remoteUsage(type);
    if (usage === undefined) return;
    if (pressed) {
      down.current.add(usage);
      OdpReceiver.key(usage, true, 0);
    } else if (up && down.current.delete(usage)) OdpReceiver.key(usage, false, 0);
  });

  // Game controllers: as controllers to a computer that takes them (ODP 1.1); otherwise Vega makes them presses.
  useGamepadEventHandler((e) => {
    if (!state.current.tiles.length || state.current.here !== null || !OdpReceiver.controllersTaken()) return;
    const id = e.deviceIdentifier?.uniqueId || `${e.deviceIdentifier?.vendorId}:${e.deviceIdentifier?.productId}`;
    let pad = pads.current.get(id);
    if (!pad) {
      const used = new Set([...pads.current.values()].map((p) => p.index));
      const index = [0, 1, 2, 3].find((i) => !used.has(i));
      if (index === undefined) return;
      pad = {index, state: restingPad()};
      pads.current.set(id, pad);
    }
    pad.state = padEvent(pad.state, e);
    const p = pad.state;
    OdpReceiver.pad(pad.index, p.buttons, p.lt, p.rt, p.lx, p.ly, p.rx, p.ry);
  });

  const panelLines = (all: string[], chosen: number) => {
    const step = all.length > 7 ? {size: 19, gap: 42} : {size: 24, gap: 60};
    return all.map((l, i) => (
      <View key={i} style={[styles.line, {height: u(step.gap - 8), marginBottom: u(8)}, i === chosen ? styles.chosen : null]}>
        <Text numberOfLines={1} style={{color: C.ink, fontSize: u(step.size)}}>
          {l}
        </Text>
      </View>
    ));
  };

  if (showing) {
    const n = tiles.length;
    const cols = n <= 1 ? 1 : 2;
    const rows = n <= 2 ? 1 : 2;
    return (
      <View style={styles.stage}>
        {tiles.map((t, k) => {
          const pic = pictures.current.get(t.slot);
          if (!pic) return null;
          const style = {
            left: `${(100 / cols) * (k % cols)}%`,
            top: `${(100 / rows) * Math.floor(k / cols)}%`,
            width: `${100 / cols}%`,
            height: `${100 / rows}%`,
          } as const;
          return (
            <View key={t.slot} style={[styles.tile, style, n > 1 && t.slot === focused ? styles.focused : null]}>
              <KeplerVideoSurfaceView
                style={styles.video}
                scalingmode="fit"
                onSurfaceViewCreated={(h: string) => pic.attach(h)}
                onSurfaceViewDestroyed={(h: string) => pic.detach(h)}
              />
            </View>
          );
        })}
        {here !== null ? (
          <View style={[styles.at, styles.panel, {left: u(360), width: u(560), top: u(40)}]}>
            <Text style={[styles.bold, {color: C.ink, fontSize: u(30), marginBottom: u(18)}]}>This screen</Text>
            {panelLines(hereLines().map((l) => l.label), here)}
            <Text style={{color: C.muted, fontSize: u(18), marginTop: u(6)}}>◀ ▶ change · OK chooses · Back closes</Text>
          </View>
        ) : hinting ? (
          <View style={[styles.at, {left: 0, right: 0, top: u(40), alignItems: 'center'}]}>
            <Text style={styles.hint}>Press Menu for this screen's sound and stop</Text>
          </View>
        ) : null}
      </View>
    );
  }

  const dim = settings ? 0.4 : 1;
  const title =
    page === 'about'
      ? 'About this screen'
      : page === 'forget'
        ? paired === 1
          ? 'Forget the computer paired here?'
          : `Forget the ${paired} computers paired here?`
        : page === 'rename'
          ? 'Rename this screen'
          : 'This screen';
  const hint = page === 'main' ? 'OK chooses · Back closes' : page === 'rename' ? 'Enter keeps the name · Back leaves it' : 'OK chooses · Back goes back';
  // The name as large as fits 1136 wide, 84 at most.
  const nameSize = Math.max(40, Math.min(84, 1136 / (Math.max(1, name.length) * 0.62)));
  return (
    <View style={styles.rest}>
      <View style={{opacity: dim, flex: 1}}>
        <View style={[styles.at, {left: u(72), top: u(56), flexDirection: 'row', alignItems: 'center'}]}>
          <Image source={require('./omninput-tile.png')} style={{width: u(40), height: u(40), borderRadius: u(8)}} />
          <Text style={[styles.bold, {color: C.ink, fontSize: u(26), marginLeft: u(14)}]}>Omninput</Text>
        </View>
        <Text style={[styles.at, {right: u(72), top: u(60), color: C.muted, fontSize: u(26)}]}>{clock}</Text>
        <Text style={[styles.at, {left: u(72), top: u(196), color: C.muted, fontSize: u(22)}]}>{room ? 'Meeting room' : 'This screen is'}</Text>
        <Text numberOfLines={1} style={[styles.at, styles.bold, {left: u(72), top: u(222 + (84 - nameSize) * 0.5), width: u(1136), color: C.ink, fontSize: u(nameSize)}]}>
          {name}
        </Text>
        {problem ? <Text style={[styles.at, {left: u(72), top: u(340), width: u(1136), color: C.amber, fontSize: u(20)}]}>{problem}</Text> : null}
        <View style={[styles.at, styles.card, {left: u(72), top: u(420), width: u(320), height: u(220)}]}>
          <Text style={[styles.bold, {color: C.green, fontSize: u(34)}]}>1</Text>
          <Text style={{color: C.ink, fontSize: u(20), marginTop: u(14)}}>
            On your computer, open <Text style={styles.bold}>Omninput</Text>, then <Text style={styles.bold}>Screens</Text>.
          </Text>
        </View>
        <View style={[styles.at, styles.card, {left: u(408), top: u(420), width: u(320), height: u(220)}]}>
          <Text style={[styles.bold, {color: C.green, fontSize: u(34)}]}>2</Text>
          {pin ? (
            <>
              <Text style={{color: C.ink, fontSize: u(20), marginTop: u(14)}}>Type this PIN on the computer:</Text>
              <Text style={[styles.bold, {color: C.green, fontSize: u(56), marginTop: u(4)}]}>{pin.slice(0, 3) + ' ' + pin.slice(3)}</Text>
            </>
          ) : (
            <Text style={{color: C.ink, fontSize: u(20), marginTop: u(14)}}>
              Choose <Text style={styles.bold}>{name}</Text>. Press <Text style={styles.bold}>OK</Text> here if it asks for a PIN.
            </Text>
          )}
        </View>
        <View style={[styles.at, styles.card, {left: u(908), top: u(420), width: u(300), height: u(110)}]}>
          <Text style={{color: C.ink, fontSize: u(19)}}>No Omninput yet?</Text>
          <Text style={{color: C.link, fontSize: u(19), marginTop: u(4)}}>omninput.app/get</Text>
        </View>
        <Text style={[styles.at, {left: u(72), top: u(654), color: C.muted, fontSize: u(18)}]}>
          {address ? (
            <>
              Not listed? Add it by address: <Text style={styles.bold}>{address}</Text> ·{' '}
            </>
          ) : null}
          Press <Text style={styles.bold}>▼</Text> for this screen's settings
        </Text>
      </View>
      {settings ? (
        <View style={[styles.at, {left: u(360), width: u(560), top: 0, bottom: 0, justifyContent: 'center'}]}>
          <View style={styles.panel}>
            <Text numberOfLines={1} adjustsFontSizeToFit style={[styles.bold, {color: C.ink, fontSize: u(30), marginBottom: u(18)}]}>
              {title}
            </Text>
            {page === 'forget' ? (
              <Text style={{color: C.muted, fontSize: u(20), marginLeft: u(18), marginBottom: u(10)}}>
                To show here again, each needs the PIN this screen shows.
              </Text>
            ) : null}
            {renaming ? (
              <TextInput
                style={[styles.line, styles.chosen, {color: C.ink, fontSize: u(24)}]}
                value={newName}
                autoFocus
                onChangeText={setNewName}
                onSubmitEditing={() => {
                  const n = newName.trim();
                  if (n) OdpReceiver.rename(n);
                  toMain('rename');
                  readInfo();
                }}
              />
            ) : (
              panelLines(lines, item)
            )}
            <Text style={{color: C.muted, fontSize: u(18), marginTop: u(6)}}>{hint}</Text>
          </View>
        </View>
      ) : null}
    </View>
  );
};

const styles = StyleSheet.create({
  stage: {flex: 1, backgroundColor: '#000'},
  tile: {position: 'absolute'},
  focused: {borderWidth: 2, borderColor: '#4C9BFF'},
  video: {flex: 1},
  rest: {flex: 1, backgroundColor: C.night},
  at: {position: 'absolute'},
  bold: {fontWeight: '700'},
  card: {backgroundColor: C.card, borderColor: C.line, borderWidth: 1, borderRadius: u(18), padding: u(22)},
  panel: {backgroundColor: '#121C25', borderColor: C.line, borderWidth: 1, borderRadius: u(18), padding: u(28)},
  hint: {color: C.ink, fontSize: u(20), backgroundColor: 'rgba(18,28,37,0.87)', borderRadius: u(12), paddingHorizontal: u(20), paddingVertical: u(8), overflow: 'hidden'},
  line: {justifyContent: 'center', paddingHorizontal: u(18), borderRadius: u(12), borderWidth: 2, borderColor: 'transparent'},
  chosen: {borderColor: C.green, backgroundColor: 'rgba(46,224,164,0.12)'},
});
