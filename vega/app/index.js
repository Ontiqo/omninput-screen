// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

import {AppRegistry, LogBox} from 'react-native';
import {App} from './src/App';
import {name as appName} from './app.json';

// Debug builds: no warning banner over the screen (as Amazon's template does).
LogBox.ignoreAllLogs();

AppRegistry.registerComponent(appName, () => App);
