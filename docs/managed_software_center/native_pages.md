# Customizing native pages in Managed Software Center

All pages are native SwiftUI pages. They do not use HTML templates: files in the `templates` folder of `custom.zip` are ignored. To change the pages, set the `CustomPages` preference in the `ManagedInstalls` domain, with a configuration profile or any other way you manage Munki's preferences.

`CustomPages` is a dictionary. All keys are optional, and each one replaces the built-in layout as a whole.

| Key | Replaces |
| --- | --- |
| `showcase` | The banner at the top of the Software page. Replaces `showcase_template.html` |
| `software` | The Software page below its banner. Also used for one category, for one developer and for search results |
| `categories` | The Categories page |
| `myitems` | The My Items page |
| `updates` | The Updates page, also while Munki checks for updates or installs them |
| `detail` | The page with details about an item or an update |
| `notfound` | What is shown for an address that doesn't exist |
| `footer` | The footer of native pages, except the detail page, which has none |

To remove the banner or the footer, set `blocks` to an empty array.

Pages start below the window's toolbar, except that the banner starts at the top of the window, and the footer stays at the bottom of the window when a page is short.

If an entry has no blocks that can be shown, Managed Software Center uses the built-in layout and writes a message to its debug log.

## Example: your own banner

Put the images in the `resources` folder of `custom.zip`. The banner is 200 points high. An image that is 3200 by 400 pixels fills a window that is 1600 points wide.

```xml
<key>CustomPages</key>
<dict>
    <key>showcase</key>
    <dict>
        <key>blocks</key>
        <array>
            <dict>
                <key>type</key><string>slideshow</string>
                <key>full_width</key><true/>
                <key>height</key><integer>200</integer>
                <key>slides</key>
                <array>
                    <dict>
                        <key>source</key><string>custom/resources/welcome.jpg</string>
                        <key>label</key><string>Welcome</string>
                    </dict>
                    <dict>
                        <key>source</key><string>custom/resources/help.jpg</string>
                        <key>url</key><string>https://help.example.com</string>
                        <key>label</key><string>Get help</string>
                    </dict>
                </array>
            </dict>
        </array>
    </dict>
</dict>
```

## Example: your own My Items page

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
| `button` | `action`, `text` | A button. See the actions below |
| `formatted_text` | `text`, `more_label`, `more_text` | Text whose values can have HTML in them, such as `${description}`. If `line_limit` cuts it off, `more_label` is the name of a link that shows all of it, followed by `more_text` |
| `row` | `blocks` | Blocks side by side |
| `column` | `blocks` | Blocks on top of each other |
| `grid` | `blocks`, and the same keys for columns as `list` | Blocks in columns |
| `list` | `items`, `blocks`, `empty_blocks`, `max_rows`, `row_dividers` | `blocks` once for each item, or `empty_blocks` if there are none. `items` is the name of a list, for pages that have more than one |
| `link_list` | `items`, `text`, `url`, `separator` | A link for each item, one after the other like words |
| `slideshow` | `slides`, `interval`, `height` | Images that take turns. Each slide has a `source`, and can have a `url` and a `label`. `interval` is in seconds, 7.5 by default |
| `divider` | | A line |
| `spacer` | | Empty space that pushes the blocks of a row or column apart |
| `spinner` | `label` | A progress spinner |
| `progress` | `value`, `label` | A progress bar. `value` is a number from 0 to 100. If it is empty or negative, the bar only shows that something is going on |
| `info` | `text`, `more_text`, `label` | An icon that opens a sheet with the text. `font_size` and `color` are for the icon |

`label` describes an image, link, slide, spinner or progress bar for VoiceOver. VoiceOver skips images, spinners and slides without one, except for slides with a `url`. Give those a `label` too, because VoiceOver otherwise reads the address. Semibold or bold `text` with a `font_size` of 16 or more is a heading for VoiceOver.

Buttons can have these actions:

- `item_action`: installs, removes, updates or cancels, depending on the item's status
- `download_anyway`: explains why an update was not downloaded on a low data connection, and offers to download it
- `update_all`: starts all updates, checks for updates if there are none, or stops
- `show_apple_updates`: opens Software Update

`source` is a path inside Managed Software Center's html folder, as in HTML templates: `icons/Firefox.png` for one of Munki's icons, or `custom/resources/logo.png` for a file in `custom.zip`. It can also be the address of an image on a web server. `label` describes an image or link to assistive technologies.

These keys work on any block:

- `show_if`, `hide_if`: the name of a value, such as `developer`. The block is shown only if the value is there, or only if it isn't
- `show_for_status`, `hide_for_status`: arrays of item statuses, such as `installed`, `will-be-removed` or `downloading`
- `padding_top`, `padding_bottom`

Buttons also have `disable_if`, which works like `show_if`.

The number of columns of lists and grids depends on the page's width: two, three from 1000 points, and four from 1400 points. To change that, use one of these:

- `columns`: always the same number of columns
- `column_breakpoints`: an array with the smallest page width for one column, for two columns, and so on. `[0, 0, 1280]` means two columns, and three from 1280 points

`column_spacing` is the space between columns, up to 200 points.

These set the style:

- `font_size`, `font_weight` (`regular`, `medium`, `semibold`, `bold`), `line_limit`, `uppercase`, `selectable`
- `color`, and `background_color` for buttons, rows, columns and grids: `primary`, `secondary`, `accent`, `warning`, a hex value such as `#077BFF`, or a dictionary with hex values for `light` and `dark`
- `alignment`: `leading`, `center` or `trailing`, for text and columns
- `spacing`, `width`, `height`, for rows and columns. `height` and `min_width` also work on buttons, and `spacing` on lists and grids
- `full_width`, for rows, columns, grids and slideshows that are not inside another block: true to reach the edges of the page
- `fill_width`, for columns: false to make a column only as wide as its contents

## Placeholders

`text`, `label`, `url` and `source` can contain the same kind of `${name}` placeholders as HTML templates. A placeholder without a value is empty.

- For all pages: `SoftwareLabel`, `CategoriesLabel`, `MyItemsLabel`, `UpdatesLabel`
- For `myitems`: `my_items_header_label`, `primary_results_text`, `secondary_results_text`
- For `software`: `header_text`, `has_categories`, `primary_results_text`, `secondary_results_text`. Its list named `categories` has `category_name` and `category_link`
- For `categories`: `header_text`, `primary_results_text`, `secondary_results_text`. Its items have `category_name`, `category_link`, and `item1_icon`, `item1_display_name` and `item1_detail_link`, also for `item2` and `item3`
- For `detail`, the values of the item, and `developer_link`, `category_link`, `dueLabel`, `short_due_date`, `restart_action_text`, `requires_restart`, `requires_logout`, `hide_cancel_button`, `hide_low_data_button`, `low_data_action_text`, `informationLabel`, `developerLabel`, `sizeLabel`, `categoryLabel`, `versionLabel`, `statusLabel`, `typeLabel`, `moreInCategoryLabel`, `moreByDeveloperLabel`, `seeAllLocalizedString`. Its lists are named `more_in_category` and `more_by_developer`
- For `updates`:
  - The pending updates: `update_count`, `warning_text`, `install_btn_label`, `show_update_button`, `update_button_disabled`
  - Progress, or that there is nothing to do: `primary_status_text`, `secondary_status_text`, `checking` while Munki is busy, and `progress` from 0 to 100
  - Its lists `apple_updates`, `updates`, `problem_updates`, `other_updates` and `suggested_removals`. They are empty while Munki is busy. For each list there is a value that starts with `has_`, such as `has_other_updates`, if the list has items
  - Titles: `apple_update_count`, `apple_update_warning_text`, `show_apple_updates_label`, `problem_updates_header_message`, `other_updates_header_message`, `optional_uninstalls_header_message`, `optional_uninstalls_more_info_text`
  - Its items also have `hide_cancel_button`, `hide_low_data_button`, `low_data_action_text`, `requires_restart`, `requires_logout` and `more_link_text`
- For `notfound`: `item_not_found_title`, `item_not_found_message`
- For each item in a list, the values of the page and: `display_name`, `developer`, `category`, `icon`, `detail_link`, `version_label`, `display_version`, `display_version_and_size`, `size`, `status_text`, `short_action_text`, `long_action_text`, `myitem_action_text`, and the item's other values

Values that contain HTML are shown as plain text, except in `formatted_text`, which understands bold, italic, underlined and crossed out text, links, colors, images, lists and line breaks. The `_escaped` and `_quoted` names from HTML templates don't exist here, because nothing needs escaping.

To translate your own text, add it as a key to `strings/<language>.lproj/Localizable.strings` in `custom.zip`.
