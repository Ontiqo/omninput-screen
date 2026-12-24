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
const DEFAULT_NAME = 'Fire TV';
const VERSION: string = require('../package.json').version;
// omninput-screen SCREENS.md's colours.
const C = {night: '#0A1016', ink: '#E9F1F5', muted: '#A3B3BD', green: '#2EE0A4', link: '#6CC9EA', card: 'rgba(18,28,37,0.82)', line: '#22303B', amber: '#F5C26B'};
// The layout is SCREENS.md's 1280 x 720; Vega lays a 1080p screen out in 960 x 540 units.
const K = Dimensions.get('window').width / 1280;
const u = (n: number) => n * K;
// The time as this device shows it (12 or 24 hours).
const hhmm = () => {
  const d = new Date();
  try {
    return d.toLocaleTimeString([], {hour: 'numeric', minute: '2-digit'});
  } catch {
    return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
  }
};

// Against burn-in (SCREENS.md): the resting screen's places, in the 1280 x 720 layout's units, a new one every five
// minutes, and dimmed after ten idle minutes.
const PLACES = [[0, 0], [10, 4], [14, -6], [4, -12], [-8, -10], [-14, 0], [-10, 10], [2, 12]];
const DRIFT_MS = 5 * 60000;
const DIM_AFTER_MS = 10 * 60000;
const place = () => Math.floor(Date.now() / DRIFT_MS) % PLACES.length;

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
  const [drift, setDrift] = useState(place());
  const [idle, setIdle] = useState(false);
  const quietSince = useRef(Date.now());
  const wake = useCallback(() => {
    quietSince.current = Date.now();
    setIdle(false);
  }, []);
  const renaming = page === 'rename';

  const pictures = useRef(new Map<number, Picture>());
  const info = useRef({port: 0, fingerprint: '', paired: false});
  const held = useRef<{timer: ReturnType<typeof setTimeout> | null; fired: boolean}>({timer: null, fired: false});
  // OK is still down from opening the settings by holding it.
  const stillHeld = useRef(false);
  const pads = useRef(new Map<string, {index: number; state: PadState}>());
  const state = useRef({tiles, focused, settings, room, name, page});
  state.current = {tiles, focused, settings, room, name, page};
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
          wake();
          const slot = e.slot as number;
          pictures.current.get(slot)?.close();
          pictures.current.delete(slot);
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
  }, [focus, readInfo, setRoom, wake]);

  // The clock on the resting screen.
  useEffect(() => {
    const t = setInterval(() => {
      setClock(hhmm());
      setDrift(place());
      setIdle(Date.now() - quietSince.current > DIM_AFTER_MS);
    }, 15000);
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

  useTVEventHandler((evt) => {
    wake();
    const type = evt.eventType;
    const down = evt.eventKeyAction === 0;
    const up = evt.eventKeyAction === 1;
    const s = state.current;
    if (s.settings) {
      // OK still held from opening them chooses nothing.
      if (type === 'select' && stillHeld.current) {
        if (up) stillHeld.current = false;
        return;
      }
      if (renaming || !down) return;
      if (type === 'up') setItem((i) => (i + lines.length - 1) % lines.length);
      else if (type === 'down') setItem((i) => (i + 1) % lines.length);
      else if (type === 'select') choose(item);
      else if (type === 'playpause') setSettings(false);
      return;
    }
    if (!s.tiles.length) {
      // At rest: OK shows the PIN (held: the settings, at the meeting room's line); Down or Play/Pause opens the settings.
      if ((type === 'down' || type === 'playpause') && down) {
        setItem(0);
        setPage('main');
        setSettings(true);
      } else if (type === 'select' && down) {
        held.current.fired = false;
        held.current.timer = setTimeout(() => {
          held.current.fired = true;
          stillHeld.current = true;
          setItem(Math.max(0, items.findIndex((i) => i.id === 'room')));
          setPage('main');
          setSettings(true);
        }, HOLD_MS);
      } else if (type === 'select' && up) {
        if (held.current.timer) clearTimeout(held.current.timer);
        if (!held.current.fired) OdpReceiver.pairing(true);
      }
      return;
    }
    // Several computers: OK held moves the remote to the next one (pressed, it goes as usual).
    if (type === 'select' && s.tiles.length > 1) {
      if (down) {
        held.current.fired = false;
        held.current.timer = setTimeout(() => {
          held.current.fired = true;
          const i = s.tiles.findIndex((t) => t.slot === s.focused);
          focus(s.tiles[(i + 1) % s.tiles.length].slot);
        }, HOLD_MS);
      } else if (up) {
        if (held.current.timer) clearTimeout(held.current.timer);
        if (!held.current.fired) sendKey(0x28);
      }
      return;
    }
    // A meeting room: Back held sends the presenter away (pressed, it goes as Escape).
    if (type === 'back' && s.room) {
      if (down) {
        held.current.fired = false;
        held.current.timer = setTimeout(() => {
          held.current.fired = true;
          if (s.focused) OdpReceiver.end(s.focused);
        }, HOLD_MS);
      } else if (up) {
        if (held.current.timer) clearTimeout(held.current.timer);
        if (!held.current.fired) sendKey(0x29);
      }
      return;
    }
    const usage = remoteUsage(type);
    if (usage !== undefined && (down || up)) OdpReceiver.key(usage, down, 0);
  });

  // Game controllers: as controllers to a computer that takes them (ODP 1.1); otherwise Vega makes them presses.
  useGamepadEventHandler((e) => {
    if (!state.current.tiles.length || !OdpReceiver.controllersTaken()) return;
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
      </View>
    );
  }

  const dim = settings ? 0.4 : idle ? 0.45 : 1;
  const [dx, dy] = PLACES[drift];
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
  const step = lines.length > 7 ? {size: 19, gap: 42} : {size: 24, gap: 60};
  // The name as large as fits 1136 wide, 84 at most.
  const nameSize = Math.max(40, Math.min(84, 1136 / (Math.max(1, name.length) * 0.62)));
  return (
    <View style={styles.rest}>
      <View style={{opacity: dim, flex: 1, transform: [{translateX: u(dx)}, {translateY: u(dy)}]}}>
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
                maxLength={64}
                onChangeText={setNewName}
                onSubmitEditing={() => {
                  // Empty: the device's own name again.
                  OdpReceiver.rename(newName.trim());
                  toMain('rename');
                  readInfo();
                }}
              />
            ) : (
              lines.map((l, i) => (
                <View key={l} style={[styles.line, {height: u(step.gap - 8), marginBottom: u(8)}, i === item ? styles.chosen : null]}>
                  <Text numberOfLines={1} style={{color: C.ink, fontSize: u(step.size)}}>
                    {l}
                  </Text>
                </View>
              ))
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
  focused: {borderWidth: u(3), borderColor: C.green},
  video: {flex: 1},
  rest: {flex: 1, backgroundColor: C.night},
  at: {position: 'absolute'},
  bold: {fontWeight: '700'},
  card: {backgroundColor: C.card, borderColor: C.line, borderWidth: 1, borderRadius: u(18), padding: u(22)},
  panel: {backgroundColor: '#121C25', borderColor: C.line, borderWidth: 1, borderRadius: u(18), padding: u(28)},
  line: {justifyContent: 'center', paddingHorizontal: u(18), borderRadius: u(12), borderWidth: 2, borderColor: 'transparent'},
  chosen: {borderColor: C.green, backgroundColor: 'rgba(46,224,164,0.12)'},
});
