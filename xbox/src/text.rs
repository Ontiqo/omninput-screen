// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Typing a name with the console's own keyboard (renaming this screen): a text-edit context the system keyboard
//! types into (CoreTextEditContext), shown with the input pane. The app draws what is typed; when the keyboard
//! closes, the app asks whether to keep it, so closing the keyboard is never taken as a choice.

use std::sync::{Arc, Mutex};
use windows::core::HSTRING;
use windows::Foundation::TypedEventHandler;
use windows::UI::Text::Core::{CoreTextEditContext, CoreTextInputScope, CoreTextRange, CoreTextSelectionRequestedEventArgs, CoreTextServicesManager, CoreTextTextRequestedEventArgs, CoreTextTextUpdatingEventArgs};
use windows::UI::ViewManagement::{InputPane, InputPaneVisibilityEventArgs};

#[derive(Default)]
struct State {
    /// What is typed, in UTF-16 (the context's positions are UTF-16 units).
    text: Vec<u16>,
    /// The keyboard closed.
    closed: bool,
}

/// One name being typed.
pub struct Entry {
    context: CoreTextEditContext,
    state: Arc<Mutex<State>>,
    pane: InputPane,
    hiding: i64,
}

impl Entry {
    /// Opens the keyboard with `initial` typed in. Err: no keyboard here (a desktop window, in checks).
    pub fn start(initial: &str) -> windows::core::Result<Entry> {
        let state = Arc::new(Mutex::new(State { text: initial.encode_utf16().collect(), closed: false }));
        let context = CoreTextServicesManager::GetForCurrentView()?.CreateEditContext()?;
        context.SetInputScope(CoreTextInputScope::Text)?;
        let s = state.clone();
        context.TextRequested(&TypedEventHandler::new(move |_, args: windows::core::Ref<CoreTextTextRequestedEventArgs>| {
            if let Some(a) = args.as_ref() {
                let text = s.lock().unwrap().text.clone();
                a.Request()?.SetText(&HSTRING::from_wide(&text))?;
            }
            Ok(())
        }))?;
        let s = state.clone();
        context.SelectionRequested(&TypedEventHandler::new(move |_, args: windows::core::Ref<CoreTextSelectionRequestedEventArgs>| {
            if let Some(a) = args.as_ref() {
                let end = s.lock().unwrap().text.len() as i32;
                a.Request()?.SetSelection(CoreTextRange { StartCaretPosition: end, EndCaretPosition: end })?;
            }
            Ok(())
        }))?;
        let s = state.clone();
        context.TextUpdating(&TypedEventHandler::new(move |_, args: windows::core::Ref<CoreTextTextUpdatingEventArgs>| {
            if let Some(a) = args.as_ref() {
                let range = a.Range()?;
                let new: Vec<u16> = a.Text()?.to_string().encode_utf16().collect();
                let mut st = s.lock().unwrap();
                let len = st.text.len() as i32;
                let (from, to) = (range.StartCaretPosition.clamp(0, len) as usize, range.EndCaretPosition.clamp(0, len) as usize);
                let (from, to) = (from.min(to), from.max(to));
                // A line break (the keyboard's Enter) ends the name rather than going into it.
                let new: Vec<u16> = new.into_iter().filter(|&c| c != 10 && c != 13).collect();
                st.text.splice(from..to, new);
                st.text.truncate(64);
            }
            Ok(())
        }))?;
        let pane = InputPane::GetForCurrentView()?;
        let s = state.clone();
        let hiding = pane.Hiding(&TypedEventHandler::new(move |_, _: windows::core::Ref<InputPaneVisibilityEventArgs>| {
            s.lock().unwrap().closed = true;
            Ok(())
        }))?;
        context.NotifyFocusEnter()?;
        let _ = pane.TryShow();
        Ok(Entry { context, state, pane, hiding })
    }

    /// What is typed so far.
    pub fn text(&self) -> String {
        String::from_utf16_lossy(&self.state.lock().unwrap().text)
    }

    /// The keyboard has closed: the app asks whether to keep the name.
    pub fn closed(&self) -> bool {
        self.state.lock().unwrap().closed
    }
}

impl Drop for Entry {
    fn drop(&mut self) {
        let _ = self.context.NotifyFocusLeave();
        let _ = self.pane.RemoveHiding(self.hiding);
        let _ = self.pane.TryHide();
    }
}
