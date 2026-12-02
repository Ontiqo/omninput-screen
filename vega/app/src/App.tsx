// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Omninput Screen on Vega OS: the resting screen (this screen's name, the PIN, its address), the computers' pictures
// side by side, the settings, and the remote and game controllers back to the computer shown. The protocol is
// odp's reference receiver in the OdpReceiver Turbo Module, as on Android TV, Apple TV and Xbox.
import React, {useCallback, useEffect, useMemo, useRef, useState} from 'react';
import {DeviceEventEmitter, Dimensions, StyleSheet, Text, TextInput, View} from 'react-native';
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
type Item = 'rename' | 'room' | 'forget';

const HOLD_MS = 800;
const DEFAULT_NAME = 'Fire TV';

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
  const [item, setItem] = useState(0);
  const [renaming, setRenaming] = useState(false);
  const [newName, setNewName] = useState('');

  const pictures = useRef(new Map<number, Picture>());
  const info = useRef({port: 0, fingerprint: '', paired: false});
  const held = useRef<{timer: ReturnType<typeof setTimeout> | null; fired: boolean}>({timer: null, fired: false});
  const pads = useRef(new Map<string, {index: number; state: PadState}>());
  const state = useRef({tiles, focused, settings, room, name});
  state.current = {tiles, focused, settings, room, name};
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
  }, [focus, readInfo, setRoom]);

  // Back: Escape on the computer while a picture shows, closes the settings, else leaves the app.
  useEffect(() => {
    const sub = back.addEventListener('backPress', () => {
      if (state.current.settings) {
        setSettings(false);
        setRenaming(false);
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
      {id: 'forget', label: 'Forget the computers paired here'},
    ],
    [room],
  );

  const choose = (id: Item) => {
    if (id === 'rename') {
      setNewName(name);
      setRenaming(true);
      return;
    }
    if (id === 'room') setRoom(!room);
    if (id === 'forget') {
      try {
        const v = JSON.parse(OdpReceiver.info() || '{}');
        for (const h of v.hosts || []) OdpReceiver.forget(h.id);
      } catch {}
      readInfo();
    }
    setSettings(false);
  };

  const sendKey = (usage: number) => {
    OdpReceiver.key(usage, true, 0);
    OdpReceiver.key(usage, false, 0);
  };

  useTVEventHandler((evt) => {
    const type = evt.eventType;
    const down = evt.eventKeyAction === 0;
    const up = evt.eventKeyAction === 1;
    const s = state.current;
    if (s.settings) {
      if (renaming || !down) return;
      if (type === 'up') setItem((i) => (i + items.length - 1) % items.length);
      else if (type === 'down') setItem((i) => (i + 1) % items.length);
      else if (type === 'select') choose(items[item].id);
      return;
    }
    if (!s.tiles.length) {
      // At rest: OK shows the PIN (held: a meeting room's screen); Down or Play/Pause opens the settings.
      if ((type === 'down' || type === 'playpause') && down) {
        setItem(0);
        setSettings(true);
      } else if (type === 'select' && down) {
        held.current.fired = false;
        held.current.timer = setTimeout(() => {
          held.current.fired = true;
          setRoom(!state.current.room);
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

  return (
    <View style={styles.rest}>
      <Text style={styles.brand}>Omninput</Text>
      <View style={styles.middle}>
        <Text style={styles.lead}>{room ? 'Meeting room' : 'This screen is'}</Text>
        <Text style={styles.name}>{name}</Text>
        {pin ? (
          <>
            <Text style={styles.step}>Type this PIN on the computer:</Text>
            <Text style={styles.pin}>{pin.slice(0, 3) + ' ' + pin.slice(3)}</Text>
          </>
        ) : (
          <Text style={styles.step}>
            On your computer, open Omninput, then Screens. Choose {name}. Press OK here if it asks for a PIN.
          </Text>
        )}
        {problem ? <Text style={styles.problem}>{problem}</Text> : null}
      </View>
      <Text style={styles.footer}>
        {(address ? `Not listed? Add it by address: ${address} · ` : '') + "Press ▼ for this screen's settings"}
      </Text>
      {settings ? (
        <View style={styles.settings}>
          <Text style={styles.settingsTitle}>This screen's settings</Text>
          {renaming ? (
            <TextInput
              style={styles.input}
              value={newName}
              autoFocus
              onChangeText={setNewName}
              onSubmitEditing={() => {
                OdpReceiver.rename(newName.trim());
                setRenaming(false);
                setSettings(false);
                readInfo();
              }}
            />
          ) : (
            items.map((it, i) => (
              <Text key={it.id} style={[styles.item, i === item ? styles.itemFocused : null]}>
                {it.label}
              </Text>
            ))
          )}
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
  // Vega lays a 1080p screen out in 960 x 540 units.
  rest: {flex: 1, backgroundColor: '#0A1016', paddingHorizontal: 64, paddingVertical: 36},
  brand: {color: '#7F8A96', fontSize: 15},
  middle: {flex: 1, justifyContent: 'center'},
  lead: {color: '#9AA5B1', fontSize: 18},
  name: {color: '#FFFFFF', fontSize: 44, fontWeight: '600', marginBottom: 20},
  step: {color: '#D6DCE2', fontSize: 18, marginBottom: 6, maxWidth: 720},
  pin: {color: '#FFFFFF', fontSize: 64, fontWeight: '700', letterSpacing: 4},
  problem: {color: '#FFB86B', fontSize: 16, marginTop: 12, maxWidth: 720},
  footer: {color: '#7F8A96', fontSize: 14},
  settings: {position: 'absolute', right: 40, top: 60, width: 400, backgroundColor: '#18222D', borderRadius: 8, padding: 16},
  settingsTitle: {color: '#9AA5B1', fontSize: 15, marginBottom: 8},
  item: {color: '#D6DCE2', fontSize: 17, paddingVertical: 7, paddingHorizontal: 8, borderRadius: 4},
  itemFocused: {backgroundColor: '#2D5B91', color: '#FFFFFF'},
  input: {color: '#FFFFFF', fontSize: 18, borderBottomWidth: 1, borderColor: '#4C9BFF', paddingVertical: 4},
});
