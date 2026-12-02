// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The receiver module lives beside the app (../receiver, a file: dependency), so Metro watches it too.
const path = require('path');
const {getDefaultConfig, mergeConfig} = require('@react-native/metro-config');

const receiver = path.resolve(__dirname, '../receiver');
module.exports = mergeConfig(getDefaultConfig(__dirname), {
  watchFolders: [receiver],
  resolver: {nodeModulesPaths: [path.resolve(__dirname, 'node_modules')]},
});
