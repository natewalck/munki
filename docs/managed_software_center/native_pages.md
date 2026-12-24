# Customizing native pages in Managed Software Center

My Items is a native SwiftUI page. It does not use HTML templates: `myitems_template.html` and `myitems_item_template.html` in `custom.zip` are ignored. To change the page, set the `CustomPages` preference in the `ManagedInstalls` domain, with a configuration profile or any other way you manage Munki's preferences.

`CustomPages` is a dictionary. Both keys are optional, and each one replaces the built-in layout as a whole.

| Key | Replaces |
| --- | --- |
| `myitems` | The My Items page, except its footer |
| `footer` | The footer of native pages. HTML pages still use `footer_template.html` |

Pages start below the window's toolbar, and the footer stays at the bottom of the window when a page is short.

If an entry has no blocks that can be shown, Managed Software Center uses the built-in layout and writes a message to its debug log.

## Example

A page with a help link above a one-column list:

```xml
<key>CustomPages</key>
<dict>
    <key>myitems</key>
    <dict>
        <key>format_version</key>
        <integer>1</integer>
        <key>blocks</key>
        <array>
            <dict>
                <key>type</key><string>text</string>
                <key>text</key><string>${my_items_header_label}</string>
                <key>font_size</key><integer>28</integer>
                <key>font_weight</key><string>bold</string>
            </dict>
            <dict>
                <key>type</key><string>link</string>
                <key>text</key><string>Need help? Contact IT.</string>
                <key>url</key><string>https://help.example.com</string>
                <key>color</key><string>accent</string>
                <key>padding_bottom</key><integer>12</integer>
            </dict>
            <dict>
                <key>type</key><string>list</string>
                <key>columns</key><integer>1</integer>
                <key>empty_blocks</key>
                <array>
                    <dict>
                        <key>type</key><string>text</string>
                        <key>text</key><string>${primary_results_text}</string>
                    </dict>
                </array>
                <key>blocks</key>
                <array>
                    <dict>
                        <key>type</key><string>row</string>
                        <key>spacing</key><integer>12</integer>
                        <key>padding_bottom</key><integer>12</integer>
                        <key>blocks</key>
                        <array>
                            <dict>
                                <key>type</key><string>image</string>
                                <key>source</key><string>${icon}</string>
                                <key>width</key><integer>48</integer>
                            </dict>
                            <dict>
                                <key>type</key><string>column</string>
                                <key>blocks</key>
                                <array>
                                    <dict>
                                        <key>type</key><string>link</string>
                                        <key>text</key><string>${display_name}</string>
                                        <key>url</key><string>${detail_link}</string>
                                    </dict>
                                    <dict>
                                        <key>type</key><string>text</string>
                                        <key>text</key><string>${status_text}</string>
                                        <key>color</key><string>secondary</string>
                                    </dict>
                                </array>
                            </dict>
                            <dict>
                                <key>type</key><string>button</string>
                                <key>action</key><string>item_action</string>
                                <key>text</key><string>${short_action_text}</string>
                            </dict>
                        </array>
                    </dict>
                </array>
            </dict>
        </array>
    </dict>
</dict>
```

## Blocks

Every block has a `type`. Blocks and keys that Managed Software Center doesn't know are skipped, so a layout written for a newer version still loads.

| Type | Keys | Shows |
| --- | --- | --- |
| `text` | `text` | Text |
| `image` | `source`, `width`, `height`, `label` | An image |
| `link` | `url`, and either `text` or `blocks`; `label` | Something to click. `url` can be `munki:`, `http:`, `https:` or `mailto:` |
| `button` | `action`, `text` | A button. The only action is `item_action`, which installs, removes, updates or cancels, depending on the item's status |
| `row` | `blocks` | Blocks side by side |
| `column` | `blocks` | Blocks on top of each other |
| `list` | `blocks`, `empty_blocks`, `columns` | `blocks` once for each item, or `empty_blocks` if there are none. Without `columns`, the window's width decides |
| `divider` | | A line |
| `spinner` | | A progress spinner |

`source` is a path inside Managed Software Center's html folder, as in HTML templates: `icons/Firefox.png` for one of Munki's icons, or `custom/resources/logo.png` for a file in `custom.zip`. `label` describes an image or link to assistive technologies.

These keys work on any block:

- `show_for_status`, `hide_for_status`: arrays of item statuses, such as `installed`, `will-be-removed` or `downloading`
- `padding_top`, `padding_bottom`

These set the style:

- `font_size`, `font_weight` (`regular`, `medium`, `semibold`, `bold`), `line_limit`, `uppercase`
- `color`, and `background_color` for buttons: `primary`, `secondary`, `accent`, `warning`, a hex value such as `#077BFF`, or a dictionary with hex values for `light` and `dark`
- `alignment`: `leading`, `center` or `trailing`, for text and columns
- `spacing`, `width`, `height`, for rows and columns. `height` also works on buttons, and `spacing` on lists

## Placeholders

`text`, `label`, `url` and `source` can contain the same kind of `${name}` placeholders as HTML templates. A placeholder without a value is empty.

- For the page: `my_items_header_label`, `primary_results_text`, `secondary_results_text`, `SoftwareLabel`, `CategoriesLabel`, `MyItemsLabel`, `UpdatesLabel`
- For each item, also: `display_name`, `developer`, `category`, `icon`, `detail_link`, `version_label`, `display_version`, `display_version_and_size`, `size`, `status_text`, `short_action_text`, `long_action_text`, `myitem_action_text`, and the item's other values

Values that contain HTML are shown as plain text. The `_escaped` and `_quoted` names from HTML templates don't exist here, because nothing needs escaping.

To translate your own text, add it as a key to `strings/<language>.lproj/Localizable.strings` in `custom.zip`.
