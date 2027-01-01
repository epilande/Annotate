<div align="center">
  <img alt="logo" width="120" src="Annotate/Assets.xcassets/AppIcon.appiconset/mac256.png" />
  <h1>Annotate</h1>
</div>

 <p align="center">
  <strong>A lightweight, keyboard-driven screen annotation tool for macOS that allows you to quickly draw, highlight, and annotate anything on your screen.</strong>
</p>

![annotate](https://github.com/user-attachments/assets/16baefb6-9fad-4702-9233-2991992ad030)

## ❓ Why?

Sometimes you need to emphasize a part of your screen or share ideas visually, and Annotate fills that gap with a simple, efficient interface. It enables real-time screen annotations using tools like pen, arrow, highlighter, rectangle, oval, counter, and text—perfect for highlighting and explaining concepts during presentations, live demos, or teaching sessions where visual annotations enhance understanding and clarity.

## ✨ Features

- 🎨 **Drawing Tools**:
  - ✒️ **Pen** tool for freehand drawing.
  - ➡️ **Arrow** tool for directional indicators.
  - 📏 **Line** tool for straight lines.
  - 🟨 **Highlighter** for emphasizing content.
  - 🔲 **Rectangle** shapes for boxing content.
  - ⭕ **Oval** shapes for highlighting areas.
  - 🕶️ **Redact** rectangles that hide confidential content with a solid, pixelated, or blurred fill. Use Solid for passwords and other secrets.
  - 🔢 **Counter** tool for adding sequential numbered circles.
  - 📝 **Text** annotations with drag & edit support, live resizing, and an optional background pill.
  - 👆 **Select** tool for moving and managing objects.
  - 🧹 **Eraser** tool for removing annotations.
- ✨ **Fade/Persist Mode:** Control whether annotations fade out after a duration or persist on the screen.
- 📌 **Always-On Mode:** Display annotations persistently without user interaction.
- 🌈 **Quick Color Picker:** Press <kbd>C</kbd> to open a glass swatch picker right on the overlay. Your choice persists across sessions, and you can change any of its ten colors in Settings.
- ↕️ **Quick Size Picker:** Press <kbd>W</kbd> for an in-overlay size ladder that adapts to the active tool, or step it with <kbd>[</kbd> and <kbd>]</kbd>.
- ⬛ **Board**: Toggle whiteboard or blackboard based on system appearance.
- 👆 **Cursor Highlight**: Visual spotlight that follows your cursor for better visibility during presentations, with background dimming you can also use on its own.
- 🎯 **Active Cursor Indicator**: Custom cursor styles to visually indicate when Annotate is active.
- 🧰 **Floating Toolbar:** Live overlay bar for tools, color, width, and quick actions, toggled with Option + Command + T. Drag it anywhere on screen; its position is remembered per display.
- 🔊 **Sounds:** Optional feedback cues for overlay on, overlay off, and clear all, with five themes to choose from.
- 🖥️ **Fullscreen Support:** Works seamlessly over fullscreen applications.
- 🎛️ **Menu Bar Integration:** Quick access via a status icon.
- 🧹 **Auto-Clear Option:** Automatically clear all drawings when toggling the overlay.
- ⌨️ **Keyboard Shortcuts:** Switch between modes and toggle the overlay with customizable keyboard shortcuts.
- ⚡ **Global Hotkey:** Toggle Annotate with a global shortcut.
- 🤖 **Shortcuts Actions:** Open the overlay, pick a tool or color, clear, switch the toolbar, Fade Mode, or board, and capture the screen or an area from the Shortcuts app.
- 🔗 **URL Scheme:** Run the same commands, except capture, from `annotate://` links in scripts, launchers, Stream Deck, or the browser.
- 🔄 **Auto-Updates:** Automatic update checking with secure, cryptographically signed updates.

## 📦 Installation

### Download Release

1. **Download the Application:**

   - Go to [latest release](https://github.com/epilande/Annotate/releases/latest) page.
   - Download the `Annotate-x.x.x.dmg` file for easy installation, or `Annotate-x.x.x.zip` for manual installation.

2. **Install the Application:**

   **Using DMG (Recommended):**

   - Open the downloaded `Annotate-x.x.x.dmg` file.
   - Drag the `Annotate.app` into your **Applications** folder.

   **Using ZIP:**

   - Unzip the downloaded `Annotate-x.x.x.zip` file.
   - Drag the `Annotate.app` file into your **Applications** folder.

3. **Run the Application:**

   - Open your **Applications** folder and double-click `Annotate.app` to launch it.

> [!NOTE]
> Requires macOS 14 (Sonoma) or later. Supports both Apple Silicon and Intel Macs.
>
> The app is code-signed and notarized for macOS Gatekeeper compatibility.

### Homebrew

Install via [Homebrew Cask](https://formulae.brew.sh/cask/annotate):

```sh
brew install --cask annotate
```

### Build from Source

1. **Clone the Repository:**

   ```sh
   git clone https://github.com/epilande/Annotate
   ```

2. **Open the Project in Xcode:**

   ```sh
   cd Annotate
   open Annotate.xcodeproj
   ```

3. **Build and Run:**
   - Ensure you have the latest version of Xcode installed.
   - Select your target macOS version, then build and run the project in Xcode.

## 🚀 Quick Start

1. Launch Annotate.
2. Press the global hotkey (configurable in Settings) to toggle the overlay.
3. Start annotating with the pen tool (Annotate remembers your last-used tool, or set a fixed default in Settings).
4. Press <kbd>Esc</kbd> to exit the overlay.

> [!TIP]
> The menu bar icon's menu opens and closes the overlay (**Show Overlay** / **Hide Overlay**), opens the color and size pickers on the active overlay, picks a tool from the **Tool** submenu, toggles the board, **Cursor Highlight**, **Background Dimming**, **Fade Mode**, **Always-On Mode**, and the toolbar, and runs actions like undo, redo, and capture.
> The icon shows whether the overlay is up and the current color. The menu shows the current tool, with checkmarks on the modes that are on.

<img width="250" alt="image" src="https://github.com/user-attachments/assets/40a94d67-29f1-49a6-9a3a-453d7f3d89e1" />

## 🎮 Usage

### Keyboard Shortcuts

> [!TIP]
> All tool shortcuts can be customized in Settings.

#### 🎨 Drawing Tools

| Key                                 | Tool                 | Description                                                                |
| ----------------------------------- | -------------------- | -------------------------------------------------------------------------- |
| <kbd>P</kbd>                        | **Pen**              | Freehand drawing                                                           |
| <kbd>L</kbd>                        | **Line**             | Draw straight lines                                                        |
| <kbd>H</kbd>                        | **Highlighter**      | Highlight areas with semi-transparent brush                                |
| <kbd>R</kbd>                        | **Rectangle**        | Draw rectangles (<kbd>Option</kbd>: center, <kbd>Shift</kbd>: square)      |
| <kbd>O</kbd>                        | **Oval**             | Draw ovals (<kbd>Option</kbd>: center, <kbd>Shift</kbd>: perfect circle)   |
| <kbd>Shift</kbd> + <kbd>R</kbd>     | **Filled Rectangle** | Draw a filled rectangle in the current color, over everything before it    |
| <kbd>Shift</kbd> + <kbd>O</kbd>     | **Filled Oval**      | Draw a filled oval in the current color, over everything before it         |
| <kbd>X</kbd>                        | **Redact**           | Hide content behind a solid, pixelated, or blurred rectangle               |
| <kbd>A</kbd>                        | **Arrow**            | Draw directional arrows                                                    |
| <kbd>N</kbd>                        | **Counter**          | Add sequential numbered circles (1, 2, 3...)                               |
| <kbd>T</kbd>                        | **Text**             | Add text annotations                                                       |
| <kbd>E</kbd>                        | **Eraser**           | Remove annotations by dragging over them                                   |

#### 🎯 Tool Settings & Selection

| Key          | Tool                   | Description                               |
| ------------ | ---------------------- | ----------------------------------------- |
| <kbd>C</kbd> | **Color Picker**       | Open the in-overlay color quick picker    |
| <kbd>W</kbd> | **Line Width**         | Open the in-overlay size quick picker     |
| <kbd>V</kbd> | **Select**             | Select, move, and manage objects          |
| <kbd>B</kbd> | **Board**              | Toggle whiteboard/blackboard              |
| <kbd>K</kbd> | **Cursor Highlight**   | Toggle cursor highlight and click effects |
| Not set      | **Background Dimming** | Toggle background dimming                 |
| Not set      | **Colors**             | Pick a palette color in one keystroke     |

#### ⚡ Quick Actions

Fade mode, toolbar visibility, size stepping, Clear All, Capture Screen, and Capture Area can be rebound in **Settings → Shortcuts**, using a single key or a modifier combination. The table shows their defaults.

| Shortcut                                              | Action               | Description                                                                |
| ----------------------------------------------------- | -------------------- | -------------------------------------------------------------------------- |
| <kbd>Space</kbd>                                      | **Toggle Fade Mode** | Switch between fade and persist modes                                      |
| <kbd>Option</kbd> + <kbd>Command</kbd> + <kbd>T</kbd> | **Toggle Toolbar**   | Show or hide the floating overlay toolbar                                  |
| <kbd>Delete</kbd>                                     | **Delete**           | Remove selected objects or most recent annotation                          |
| <kbd>Command</kbd> + <kbd>Delete</kbd>                | **Clear All**        | Remove all annotations                                                     |
| <kbd>Command</kbd> + <kbd>S</kbd>                     | **Capture Screen**   | Capture the display with its annotations as a PNG (see After Capture)      |
| <kbd>Command</kbd> + <kbd>Shift</kbd> + <kbd>S</kbd>  | **Capture Area**     | Drag out part of the display and capture it (see After Capture)            |
| <kbd>Command</kbd> + <kbd>Z</kbd>                     | **Undo**             | Undo the last action                                                       |
| <kbd>Command</kbd> + <kbd>Shift</kbd> + <kbd>Z</kbd>  | **Redo**             | Redo the last undone action                                                |
| Mouse Backward Button                                 | **Undo**             | Undo the last action (mouse button 3)                                      |
| Mouse Forward Button                                  | **Redo**             | Redo the last undone action (mouse button 4)                               |
| <kbd>Command</kbd> + <kbd>Scroll</kbd>                | **Adjust Width**     | Quickly change line width                                                  |
| <kbd>Control</kbd> + <kbd>Option</kbd> + <kbd>Command</kbd> + <kbd>Scroll</kbd> | **Resize Clear Area** | Resize the spotlight and the clear area while either shows, in any app |
| <kbd>[</kbd>                                          | **Decrease Size**    | Step stroke width, text size, or counter size down                         |
| <kbd>]</kbd>                                          | **Increase Size**    | Step stroke width, text size, or counter size up                           |
| <kbd>Shift</kbd> (while drawing)                      | **Constrain**        | Lines/Arrows: 45° angles; Pen/Highlighter: straight; Shapes: square/circle |
| <kbd>Command</kbd> + <kbd>R</kbd>                     | **Reset Counter**    | Reset counter number to 1 (Counter tool only)                              |

#### 📋 Copy/Paste (Select Mode Only)

| Shortcut                          | Action         | Description                            |
| --------------------------------- | -------------- | -------------------------------------- |
| <kbd>Command</kbd> + <kbd>A</kbd> | **Select All** | Select all objects on the canvas       |
| <kbd>Command</kbd> + <kbd>C</kbd> | **Copy**       | Copy selected objects to clipboard     |
| <kbd>Command</kbd> + <kbd>X</kbd> | **Cut**        | Cut selected objects (copy + delete)   |
| <kbd>Command</kbd> + <kbd>V</kbd> | **Paste**      | Paste objects at mouse cursor position |
| <kbd>Command</kbd> + <kbd>D</kbd> | **Duplicate**  | Duplicate selected objects with offset |

#### 🔤 Text Editing (While Typing a Label)

| Shortcut                            | Action               | Description                                        |
| ----------------------------------- | -------------------- | -------------------------------------------------- |
| <kbd>Shift</kbd> + <kbd>Enter</kbd> | **Line Break**       | Start a new line in the same label                 |
| <kbd>Command</kbd> + <kbd>+</kbd>   | **Increase Size**    | Step the label font size up one notch              |
| <kbd>Command</kbd> + <kbd>-</kbd>   | **Decrease Size**    | Step the label font size down one notch            |
| <kbd>Command</kbd> + <kbd>B</kbd>   | **Label Background** | Toggle the rounded background pill behind the text |

<kbd>Command</kbd> + <kbd>B</kbd> also works with the Text tool selected, so you can set the background on or off before you place a label.

#### 🪟 Overlay Controls

| Shortcut                                            | Action                    | Description                                                       |
| --------------------------------------------------- | ------------------------- | ----------------------------------------------------------------- |
| Custom (Settings)                                   | **Toggle Overlay**        | Show or hide the annotation overlay                               |
| Custom (Settings)                                   | **Always-On Mode**        | Persistent, non-interactive display                               |
| <kbd>Esc</kbd> or <kbd>Command</kbd> + <kbd>W</kbd> | **Close**                 | Closes the annotation overlay                                     |
| <kbd>Shift</kbd> + <kbd>Esc</kbd>                   | **Switch Mode**           | Close interactive → enable always-on                              |
| <kbd>Enter</kbd> (in text)                          | **Commit Text**           | Place the label, switching to Select if that setting is on        |
| <kbd>Command</kbd> + <kbd>Enter</kbd> (in text)     | **Commit Text**           | Place the label, same as Enter                                    |
| <kbd>Esc</kbd> (in text)                            | **Commit or Cancel Text** | Place the label if it has text, otherwise discard the empty field |

### Drawing Tools

#### Pen & Highlighter

- Click and drag to draw freehand lines
- Pen creates solid lines while highlighter creates semi-transparent, thicker strokes
- Hold <kbd>Shift</kbd> while drawing to constrain to a perfectly straight line at 45° angle increments (0°, 45°, 90°, 135°, 180°, 225°, 270°, 315°)
- Adjust line thickness with the size picker (<kbd>W</kbd>), step it with <kbd>[</kbd> and <kbd>]</kbd>, or hold <kbd>Command</kbd> and scroll

#### Quick Pickers

Color and size live in glass pickers that open right on the overlay, so you never leave what you are annotating:

- **Color Picker**: Press <kbd>C</kbd> to open the swatch picker. Change any of its ten colors in Settings → Tools
- **Size Picker**: Press <kbd>W</kbd> to open the size ladder. It adapts to the active tool: stroke widths from 1 to 24 px for drawing tools, font sizes from 12 to 120 pt for Text, and badge sizes for Counter
- **One-Key Colors**: Bind each palette color to its own key in Settings → Shortcuts, so a single keystroke changes color. **Use number keys for colors** binds <kbd>1</kbd> to <kbd>9</kbd> and <kbd>0</kbd> in palette order. While a picker is open, digits pick from it, and while typing in a label they insert text
- **Choosing**: Tap the key, then click a swatch or type its digit. Or hold the key, move over your choice, and release. Press the same key or <kbd>Esc</kbd> to dismiss without changing anything
- **Size Stepping**: Press <kbd>[</kbd> or <kbd>]</kbd> by default (customizable in Settings → Shortcuts) to step the active ladder without opening the picker. They do nothing while a picker is open, and while typing in a label they insert text; use <kbd>Command</kbd> + <kbd>+</kbd> and <kbd>Command</kbd> + <kbd>-</kbd> there instead
- **Command + Scroll**: Hold <kbd>Command</kbd> and scroll to fine-tune the active size, stroke width from 0.5 to 24 px for drawing tools or the text and counter size for those tools, with a preview at the bottom center of the screen
- **Smart Scaling**: Arrowhead sizes scale with line width for better visual balance

> [!TIP]
> Color and size persist across sessions and apply to every drawing tool. The menu bar's Color and Line Width items open the same pickers on the active overlay.

#### Shapes (Rectangle, Oval, Filled Rectangle, Filled Oval)

- Click and drag to create shapes
- Hold <kbd>Shift</kbd> while drawing to constrain rectangles to squares and ovals to perfect circles
- Hold <kbd>Option</kbd> while drawing to expand from the center point
- Combine <kbd>Shift</kbd> + <kbd>Option</kbd> for constrained shapes that expand from center

#### Layering and Filled Shapes

Annotations stack by kind, bottom to top: arrows, lines, pen strokes, highlights, rectangles, ovals, labels, counters. Within a kind, newer draws over older.

**Filled Rectangle** (<kbd>Shift</kbd> + <kbd>R</kbd>) and **Filled Oval** (<kbd>Shift</kbd> + <kbd>O</kbd>) fill the shape and its outline with the current color, and stack by when you draw them instead:

- A filled shape covers everything drawn before it, whatever the kind
- Annotations drawn after it go on top of it, stacked by kind as usual
- Another filled shape covers those in turn, and so on
- Moving a filled shape keeps its place in the stack, so it never covers annotations drawn after it
- Clicking with the Select tool picks what you see on top, and click the inside of a filled shape to select it. The Eraser removes it from anywhere inside
- Filled shapes fade in Fade Mode like other annotations; as one fades, what it covered shows again
- On the toolbar, the filled tools share the Rectangle and Oval buttons: click for the outline, <kbd>Shift</kbd>-click for the filled version. The button shows whichever version you picked last

#### Redact

Hide confidential content before you take a screenshot or share your screen:

- Press <kbd>X</kbd>, then click and drag a rectangle over the content you want to hide. <kbd>Shift</kbd> and <kbd>Option</kbd> work the same as for other shapes
- Pick the fill in **Settings → Tools → Redact Tool**:
  - **Solid** (default): an opaque block (black, or dark gray on the blackboard)
  - **Pixelate**: a coarse mosaic of the pixels under the rectangle
  - **Blur**: a heavy blur of the pixels under the rectangle
- Use **Solid** for passwords and other secrets. Pixelate and Blur keep the rough shape of the content, which can sometimes be partly recovered
- A redaction hides whatever was drawn before it; annotations you add afterwards draw on top of it
- Redactions never fade, even in Fade Mode. Remove them with Delete, the Eraser, Clear All, or undo
- Click anywhere inside a redaction with the Select tool to move it, or drag a corner or edge handle to resize it. Pixelate and Blur resample at the new spot and size

> [!NOTE]
> Pixelate and Blur read the screen under the rectangle, which macOS gates behind **Screen Recording** permission. Annotate asks for it when you pick one of those styles in Settings → Tools (never from the overlay, where the system dialog would be hidden), and uses a solid fill until it is granted (macOS may ask you to relaunch Annotate). Settings → Capture shows whether it is granted. With a whiteboard or blackboard showing, redactions always draw solid.

#### Arrow & Line

- Click and drag to create directional arrows or straight lines
- Hold <kbd>Shift</kbd> while drawing to snap to 45° angle increments for perfectly horizontal, vertical, or diagonal lines
- Arrows automatically create arrowheads pointing in the direction of the drag
- Lines create simple straight connections between two points

#### Text Annotations

- Click to place a text annotation. It grows with the text and wraps at the edge of the screen
- Click and drag to draw a fixed-width text box, like in Keynote or Figma. The text wraps inside it and the box grows downward as you type
- Press <kbd>Shift</kbd> + <kbd>Enter</kbd> to start a new line in the same label
- Type your text and press <kbd>Enter</kbd> or <kbd>Esc</kbd> to place it. <kbd>Esc</kbd> on an empty field discards it, and <kbd>Esc</kbd> while editing an existing label leaves that label untouched
- Double-click any text annotation to edit its content
- With the Text tool, drag an existing label to reposition it
- Press <kbd>Command</kbd> + <kbd>+</kbd> or <kbd>Command</kbd> + <kbd>-</kbd> while typing to resize the label
- Press <kbd>Command</kbd> + <kbd>B</kbd> to toggle a rounded background pill behind the text
- With the Text tool active and no label open, <kbd>[</kbd> and <kbd>]</kbd> step the size used for the next label
- Select a single label to resize it: drag its left or right handle to change the width, and use <kbd>W</kbd>, <kbd>[</kbd> <kbd>]</kbd>, or <kbd>Command</kbd> + scroll to change its font size. Sizing a placed label leaves the size of the next one alone

#### Counter Tool

- Click anywhere to add sequential numbered circles (1, 2, 3...)
- Numbers increment automatically with each click
- Press <kbd>Command</kbd> + <kbd>R</kbd> to reset the counter back to 1 (existing counters remain)
- Press <kbd>[</kbd> or <kbd>]</kbd> to step the badge size, or <kbd>W</kbd> to pick one

#### Select Tool

The Select tool allows you to manipulate existing annotations with precision:

- **Select Objects**: Press <kbd>V</kbd> to enter select mode

  - Click on objects to select them (lines, arrows, shapes, text, etc.)
  - Ovals and rectangles must be clicked on their edges
  - A blue dashed bounding box appears around selected objects

- **Multiple Selection**:

  - **Rectangle Selection**: Click and drag on empty space to draw a selection rectangle
    - All objects inside or touching the rectangle are selected
  - **Shift+Click**: Hold <kbd>Shift</kbd> and click objects to add/remove them from selection
  - **Shift+Rectangle**: Hold <kbd>Shift</kbd> while drawing a rectangle to add to existing selection

- **Move Objects**:

  - Click anywhere inside the blue bounding box and drag to move selected objects
  - Multiple selected objects move together, maintaining their relative positions

- **Resize Shapes**:

  - Select a single rectangle, oval, or redaction, then drag a corner handle on its bounding box, or an edge handle to change only its width or height. The opposite side stays put, and dragging past it flips the shape. A side too short to fit an edge handle has none
  - Hold <kbd>Shift</kbd> on a corner to keep the shape's proportions, <kbd>Option</kbd> to resize from the center, or both
  - Select a single line or arrow, then drag the handle at either end to move that end. Hold <kbd>Shift</kbd> to snap to 45° angles, as when drawing
  - A selected label has left and right handles for its width instead (see [Text Annotations](#text-annotations))

- **Copy/Paste/Cut/Duplicate**:

  - **Select All** (<kbd>Command</kbd>+<kbd>A</kbd>): Select all objects on the canvas
  - **Copy** (<kbd>Command</kbd>+<kbd>C</kbd>): Copy selected objects to clipboard
  - **Cut** (<kbd>Command</kbd>+<kbd>X</kbd>): Cut selected objects (copy and delete)
  - **Paste** (<kbd>Command</kbd>+<kbd>V</kbd>): Paste objects at mouse cursor position
    - Automatically switches to select mode with pasted objects selected
  - **Duplicate** (<kbd>Command</kbd>+<kbd>D</kbd>): Duplicate selected objects with a small offset
    - Keeps you in select mode with duplicated objects selected

- **Delete Selected**:

  - Press <kbd>Delete</kbd> to remove all selected objects
  - Use <kbd>Command</kbd> + <kbd>Z</kbd> to undo deletions

- **Clear Selection**: Click on empty space (without <kbd>Shift</kbd>) to deselect all objects

> [!TIP]
> The select tool makes it easy to correct mistakes, reposition elements, and build complex diagrams by moving groups of objects together.

#### Eraser Tool

The Eraser tool allows you to remove specific annotations by dragging over them:

- **Activate Eraser**: Press <kbd>E</kbd> to enter eraser mode
- **Erase Annotations**: Click and drag over any annotation to remove it
  - Works with all annotation types (pen, arrows, lines, highlighters, shapes, redactions, text, counters)
  - Annotations are removed instantly as you drag over them
  - Supports undo (<kbd>Command</kbd> + <kbd>Z</kbd>) to restore erased items

### Drawing Modes

Toggle between modes with <kbd>Space</kbd> by default, or rebind **Toggle Fade Mode** in Settings → Shortcuts. You can also turn **Fade Mode** on or off in Settings → General without opening the overlay. The menu bar's **Fade Mode** item is checked while fade mode is on and toggles it while the overlay is open.

#### Fade Mode

In fade mode, annotations stay at full opacity for a short delay and then fade out, keeping your screen clean while allowing for temporary emphasis. Set the delay with the **Fade Delay** slider in Settings → General (0.25 to 5 seconds, default 0.625). The fade-out after the delay always takes 0.625 seconds.

#### Persist Mode

In persist mode, annotations remain on screen until manually cleared, allowing you to build up complex annotations over time.

### Always-On Mode

Always-On Mode displays your annotations persistently without any user interaction capability. This mode is ideal for presentations where you need important information visible without accidental modifications, reference displays with static guides or markers, and multi-screen setups where annotations remain on secondary monitors.

#### How to use:

1. Create your annotations in normal interactive mode
2. Turn on Always-On Mode with <kbd>Shift</kbd> + <kbd>Esc</kbd> from the drawing overlay, its global hotkey (configurable in Settings), or the menu bar's **Always-On Mode** item, which is checked while it is on
3. Annotations become persistent and non-interactive: clicks reach whatever is underneath, and typing, including <kbd>Esc</kbd>, goes to the app you were in
4. Leave it in one of two ways:
   - To go back to drawing, press the overlay's global hotkey or choose **Show Overlay** in the menu bar
   - To hide the annotations, press the Always-On hotkey or choose **Always-On Mode** in the menu bar again

The menu bar's **Undo**, **Redo**, and **Clear All** still work in Always-On Mode. **Fade Mode** changes the setting, but pinned annotations don't fade until you leave Always-On Mode. **Color…** and **Line Width…** are greyed out until you leave it.

### Deletion Controls

- <kbd>Delete</kbd>: Removes the most recently added annotation.
- <kbd>Command</kbd> + <kbd>Delete</kbd>: Clear all annotations from the screen.

### Shortcuts Actions

Annotate adds these actions to the Shortcuts app, so you can run them from a shortcut, a keyboard trigger, or another automation tool:

| Action            | What it does                                                                     |
| ----------------- | -------------------------------------------------------------------------------- |
| Toggle Overlay    | Opens the overlay on the display under the pointer, or closes it.                |
| Show Overlay      | Opens the overlay. Leaves Always-On Mode first.                                  |
| Hide Overlay      | Closes the overlay on every display. Leaves Always-On Mode.                      |
| Select Tool       | Selects a tool and opens the overlay.                                            |
| Set Color         | Sets the color to a [color slot](#url-scheme), 1 to 10. Doesn't open the overlay. |
| Clear Annotations | Clears every open overlay. One Undo on any display brings them all back.         |
| Set Toolbar       | Turns the toolbar on, off, or toggles it. Doesn't open the overlay.              |
| Set Fade Mode     | Turns Fade Mode on, off, or toggles it. In Always-On Mode it applies on exit.    |
| Set Board         | Turns the whiteboard (blackboard in Dark Mode) on, off, or toggles it.           |
| Capture Screen    | Captures the display with its annotations and returns the PNG.                   |
| Capture Area      | Opens the overlay to drag out an area, then captures it and returns the PNG.     |

Select Tool, Set Color, Clear Annotations, and the Set actions show an on-screen message on any open overlay.

Capture Screen and Capture Area work as they do from the menu: the image also goes where **After Capture** says, and the overlay and notification report it. With **Copy to clipboard**, the action hands Shortcuts a temporary file and nothing is saved to the capture folder. Capture Area fails with an error if you cancel the pick.

### URL Scheme

Every Shortcuts action except Capture Screen and Capture Area also has an `annotate://` link, so anything that can open a URL can run it:

```sh
open "annotate://tool/arrow"
```

| Link                                   | What it does                                                                  |
| -------------------------------------- | ----------------------------------------------------------------------------- |
| `annotate://toggle`                    | Opens the overlay on the display under the pointer, or closes it.             |
| `annotate://show`                      | Opens the overlay. Leaves Always-On Mode first.                               |
| `annotate://hide`                      | Closes the overlay on every display. Leaves Always-On Mode.                   |
| `annotate://tool/<tool>`               | Selects a tool and opens the overlay.                                         |
| `annotate://color/<slot>`              | Sets the annotation color to a palette slot. Doesn't open the overlay.        |
| `annotate://clear`                     | Clears every open overlay. One Undo on any display brings them all back.      |
| `annotate://toolbar/<on\|off\|toggle>` | Turns the toolbar on, off, or toggles it. Doesn't open the overlay.           |
| `annotate://fade/<on\|off\|toggle>`    | Turns Fade Mode on, off, or toggles it. In Always-On Mode it applies on exit. |
| `annotate://board/<on\|off\|toggle>`   | Turns the whiteboard (blackboard in Dark Mode) on, off, or toggles it.        |

Capture has no link. Any web page or app can open a link, so links never read the screen or write to the clipboard. Use the keyboard, the menu bar icon, or the Shortcuts actions instead.

- **Tools:** `pen`, `arrow`, `line`, `highlighter`, `rectangle`, `circle` or `oval` (the Oval tool), `filledRectangle`, `filledCircle` or `filledOval` (the Filled Oval tool), `redact`, `text`, `counter`, `select`, `eraser`
- **Color slots:** `1` to `10`, in palette order: red, orange, yellow, green, cyan, blue, indigo, magenta, white, black, unless you [changed them](#tools). A slot keeps its number whatever color it holds and whichever key you bind it to

Opening a link with plain `open` brings Annotate to the front for a moment. Once the link runs, focus goes back to the app you were in, unless an interactive overlay is still open, as it is after a tool or show link. When you open several links at once, that's decided after the last one. To keep a running Annotate in the background the whole time, open the link with `open -g`.

Links show the same on-screen messages as the Shortcuts actions. Matching ignores case. A link Annotate doesn't recognize, including one with a query string or percent-encoding, does nothing. Turn links off with **Allow URL commands** in Settings → General.

Debug builds answer to `annotate-debug://` instead, so a development build never takes links meant for the installed app.

## ⚙️ Settings

Access the Settings panel from the menu bar icon or by pressing <kbd>Command</kbd> + <kbd>,</kbd>.

Settings are organized into a sidebar with six panes: **General**, **Tools**, **Board**, **Cursor**, **Capture**, and **Shortcuts**.

To find a setting, type in the search field at the top of the sidebar, or press <kbd>Command</kbd> + <kbd>F</kbd> to jump to it. The sidebar narrows to the panes, sections, and settings that match every word, including common synonyms such as "hotkey" or "radius". Click a result, or use the arrow keys and <kbd>Return</kbd>, to open its pane with the setting scrolled into view and highlighted. If a setting only shows once another one is on, the result says which and highlights that one. Turn it on, and the pane scrolls to the setting you searched for. <kbd>Esc</kbd> clears the search.

### General

- **Activation Shortcut**: Set a global keyboard shortcut to activate Annotate (requires modifier keys).
- **Always-On Mode**: Set a global keyboard shortcut to keep Annotate active without auto-hide (requires modifier keys).
- **Clear Drawings on Toggle**: Automatically clear all drawings when toggling the overlay off.
- **Hide Tool Feedback**: Disable visual feedback when switching tools.
- **Show toolbar**: Display the floating shortcut toolbar on annotation overlays. Drag the bar to reposition it; each display remembers where you left it.
- **Show shortcuts in toolbar**: Label each toolbar button with its keyboard shortcut. On by default; turn it off for an icon-only bar.
- **Toolbar Layout**: Horizontal (default) runs the bar along the bottom of the screen; Vertical runs it as a column down the left edge. Each layout remembers its own position per display.
- **Play sounds**: Play feedback sounds for overlay and clear actions. Off by default.
- **Sound Theme**: Choose between Chalk (default), Paper, Marker, Pencil, and Typewriter feedback sounds.
- **Show in Dock**: Display Annotate icon in the Dock.
- **Switch to Select after placing text**: After committing a label, switch to the Select tool with that label selected. Off by default so text mode stays selected.
- **Default Tool**: Choose which tool is selected each time the overlay is activated (defaults to last used).
- **Allow URL commands**: Run [`annotate://` links](#url-scheme) from other apps, scripts, and the browser. On by default; turn it off to ignore every link.
- **Fade Mode**: Fade annotations out after the Fade Delay. On by default; turn it off to keep them on screen until cleared.
- **Fade Delay**: How long annotations stay at full opacity in Fade Mode before fading out, from 0.25 to 5 seconds (default 0.625).

### Tools

- **Color Palette**: Click any of the ten color slots to change its color with the macOS color picker. The change shows right away in the color picker, the toolbar, and Settings → Shortcuts, and in what you draw next if that slot is selected. Annotations you've already drawn keep their colors. Click the slot again to close the color picker. An edited slot has a reset under it and in its right-click menu, and **Reset All** gives every slot its default back. Number keys, Shortcuts actions, and links keep picking the same slot. On a board, colors close to black or white swap as black and white do, so they stay visible.
- **Default Text Size**: Adjust the default font size for text annotations.
- **Label background**: Draw new text annotations on a rounded background pill for contrast.
- **Default Counter Size**: Adjust the default size for counter annotations.
- **Counter Style**: Bordered (default) draws a circle outlined in the selected color with the number in that color. Filled draws a borderless circle in the selected color with a white number, or a black one on light colors such as yellow, cyan, and white. Existing counters keep the style they were placed with.
- **Redact Tool**: Pick the **Style** (Solid, Pixelate, or Blur) for new redactions. Solid is the one to use for passwords and other secrets. Pixelate and Blur point to the Capture pane, which shows the Screen Recording permission status.

### Board

- **Enable Board**: Show whiteboard or blackboard background.
- **Board Opacity**: Adjust board background transparency (10-100%).

### Cursor

- **Cursor Style**: Choose how the cursor appears while annotating (None, Outline, Circle, Crosshair).
- **Cursor Size**: Adjust the size of circle or crosshair cursor indicators (8-24px).
- **Enable Cursor Spotlight**: Show a visual spotlight following your cursor.
- **Spotlight Size**: Adjust the size of the cursor spotlight (30-100). To change it without opening Settings, hold <kbd>Control</kbd> + <kbd>Option</kbd> + <kbd>Command</kbd> and scroll while the spotlight or dimming shows: up grows it, down shrinks it. This works in any app and on the overlay, and the app below doesn't scroll. Clicks are held back from the app below while the three keys are down.
- **Dim Background**: Darken the screen except a clear area around the cursor, with or without the spotlight. Dimming you turn on while the spotlight is off stays on until you turn it off. Dimming you turn on while the spotlight is on turns off with it.
- **Dimming Amount**: Adjust how dark the background gets (20-90%).
- **Clear Area Size**: Adjust the size of the clear area while dimming without the spotlight. It is the same setting as Spotlight Size, which sizes both, and the same scroll changes it.
- **Dim Automatically**: Turn on background dimming whenever the spotlight is enabled.
- **Dimming Shortcut Shows Spotlight**: Make the Toggle Background Dimming shortcut also enable the spotlight. Shown once that shortcut has a key. Off by default, and on after upgrading from 1.10.0 or earlier with the shortcut already assigned, since it worked that way.
- **Enable Click Effect**: Show a ripple on click and a highlight while holding.
- **Click Effect Size**: Adjust the size of the click ripple and hold highlight (30-100).
- **Effect Color**: Choose the color used for the spotlight and click effects from the default color palette. Editing the palette doesn't change these.
- **Only Show While Annotating**: Show the spotlight, dimming, and click effects only while the overlay is active.
- **Hide Cursor Effects In**: Suppress spotlight, dimming, and click effects while one of these apps is focused (e.g. UTM, games, or remote desktop clients).

The spotlight and the clear area start larger and narrow to their size when they turn on. Turn on **Reduce Motion** in System Settings → Accessibility to skip that.

Cursor effects hide while the macOS screenshot selection (<kbd>Shift</kbd> + <kbd>Command</kbd> + <kbd>4</kbd> or <kbd>5</kbd>) is on screen, so they stay out of the capture. They still show in screen recordings.

### Capture

- **After Capture**: Choose what Capture Screen and Capture Area do with the image: **Save to folder**, **Copy to clipboard**, or **Both** (the default). Copy to clipboard writes no file.
- **Folder**: Captures save to `~/Pictures/Annotate` unless you pick another folder with **Choose…**. **Use Default** goes back to `~/Pictures/Annotate`. If the chosen folder is unavailable (deleted, in the Trash, or on a drive that isn't connected), captures save to `~/Pictures/Annotate` and Annotate says so, and the chosen folder is used again once it is back. **Show in Finder** opens the folder, and says so here if it can't create it.
- **Save annotation data next to screenshots**: Off by default. When on, each saved capture also gets a JSON file with the same name (`Annotate 2026-11-01 at 10.23.45.json` beside `Annotate 2026-11-01 at 10.23.45.png`, including the ` (2)` names). It lists the annotations the image shows, bottom to top, with their kind, position in points from the display's top-left corner, sRGB hex color, and creation time, plus the captured area and the capture's time on both the system clock and the wall clock. For Capture Area, an annotation is listed only when part of what it draws (a label's text) is inside the area. Filled rectangles and ovals are listed as rectangles and ellipses with `"filled": true`, in their place in the stack. Pixels under a redaction are never recorded, and an annotation is left out when a newer redaction covers any part of it, while one drawn beside a redaction stays. An annotation under a filled shape is still listed. If the JSON can't be saved, the image is still saved and Annotate says so on the overlay, or in an alert when the overlay is closed or Hide Tool Feedback is on. With **Copy to clipboard**, no file is saved, so there is no JSON either.
- **Notifications**: Each capture sends a notification with a preview. A saved capture's notification has **Show in Finder**, and clicking it does the same. Annotate asks for permission only from this pane (**Allow Notifications**), never from the overlay, where the system prompt would be hidden. If notifications are turned off, **Open System Settings** goes to Annotate's notification settings.
- **Menu bar confirmation**: After a capture reaches its destination, the menu bar icon shows a saved or copied icon in place of the pencil for 1.5 seconds, and VoiceOver announces it. Another capture while it shows restarts the time.
- **Recent Captures**: The menu bar icon's **Recent Captures** submenu, under Capture Area, lists the last 8 saved captures, newest first, each with a thumbnail and its day and time ("Today at 10:23 AM"). Hover one for its file name and folder. Each has **Copy**, **Open**, and **Show in Finder**. **Open Capture Folder** opens the folder captures go to now, creating `~/Pictures/Annotate` if needed. **Clear Menu** empties the list and leaves the files where they are; captures made after it show up as usual, and Annotate remembers the clear across launches. The list comes from the capture folder and `~/Pictures/Annotate` each time the menu opens: captures you rename or delete drop out, and choosing another folder drops the old folder's captures from the list. If the chosen folder can't be reached, the submenu says so and lists `~/Pictures/Annotate`. With **Copy to clipboard**, no file is saved, so nothing is listed. Open, Show in Finder, and Open Capture Folder close the interactive overlay first and keep its drawings; Always-On Mode stays on.
- **Capture Area**: Drag out the part of the display to capture. Escape cancels. Annotations hold their fade while you drag, and the image shows them as they were. With no overlay open, including in Always-On Mode, Capture Area opens the overlay first.
- **Screen Recording**: Shows whether Annotate has Screen Recording permission, with a shortcut to System Settings. Capture Screen, Capture Area, and the Redact tool's Pixelate and Blur styles need it. Capture works without it while a fully opaque board is showing, since the board hides the screen. If you capture without it otherwise, Annotate closes the overlay and opens this pane, which asks for access.

### Shortcuts

Customize keys and modifier combinations for tools and utilities, organized into categories, with a **Reset All to Default** action:

- **Drawing Tools**: Pen, Arrow, Line, Highlighter
- **Shapes**: Rectangle, Oval, Filled Rectangle, Filled Oval, Redact
- **Advanced Tools**: Counter, Text, Select, Eraser
- **Utilities**: Color Picker, Colors, Line Width, Toggle Board, Toggle Cursor Highlight, Toggle Background Dimming, Toggle Fade Mode, Toggle Toolbar, Decrease Size, Increase Size, Clear All, Capture Screen, Capture Area

The **Built-in Shortcuts** reference lists the fixed keys: Delete, Undo (Command + Z), Redo (Shift + Command + Z), and Escape. Editable bindings cannot conflict with another assigned action or a fixed editing command. Escape cancels recording without changing the binding.

Each row can clear its shortcut (Not Set) or restore that row's default; **Reset All to Default** restores default keys and modifier combinations and leaves dimming unset. Bindings cannot reuse the Activation or Always-On shortcuts in General Settings; changing either global shortcut also checks for conflicts with tool and utility bindings. Defaults already used by a global shortcut stay Not Set when resetting. Existing custom bindings and cleared shortcuts are preserved on upgrade; if a new action’s default is already assigned, the new action starts as Not Set. Clear All moves from its old default, Option + Delete, to Command + Delete, unless Command + Delete is already in use.

**Colors** has a keycap under each palette color, all unassigned by default. Click a keycap to record a key for that color. Recording a key another color already has swaps the two colors' keys; a key used by any other action is rejected. **Use number keys for colors** clears the colors' number keys and binds <kbd>1</kbd> to <kbd>9</kbd> and <kbd>0</kbd> in palette order, with <kbd>0</kbd> for color 10. It skips any digit already assigned to another action and says which. Right-click a color to clear its shortcut or restore its default.

**Toggle Background Dimming** is unassigned by default. Assign a key to use it while annotating. It dims without the spotlight, unless **Dimming Shortcut Shows Spotlight** is on in Cursor settings; turning dimming off never turns the spotlight off. This shortcut does not change click effects or the Dim Automatically preference.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://github.com/user-attachments/assets/fb34037d-3d94-4893-aa8d-b5946ffadcfb">
  <img width="700" alt="Annotate settings window" src="https://github.com/user-attachments/assets/a8152b88-f437-483a-9866-43669af3a515" />
</picture>

## 🔄 Auto-Updates

Annotate includes automatic update checking powered by [Sparkle](https://sparkle-project.org/):

- **Automatic Checks**: The app checks for updates once per day.
- **Manual Check**: Select **Check for Updates...** from the menu bar or use the About window.
- **Secure Updates**: All updates are cryptographically signed and verified before installation.

Updates are downloaded and installed seamlessly in the background. You'll be notified when a new version is available, with release notes and the option to install immediately or later.
