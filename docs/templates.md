# Templates

`$template` in scripts, and `Registry` of `package:pocketdox/template.dart` in Dart, run on the
[views of Dox](https://dartondox.dev/latest/the-basic/views/). A template can use the syntax of PocketBase, the one of Dox,
or both:

```js
// pb_hooks/pages.pb.js
routerAdd("GET", "/hello/{name}", (e) => {
    const html = $template.view("hello").render({ name: e.request.pathValue("name"), posts: $app.findAllRecords("posts") })
    return e.html(200, html)
})
```

```html
<!-- views/hello.html -->
@component('layout', { title: 'Hello' })
  <h1>Hello {{ name }}</h1>
  @each(post in posts)
    <p>{{ post.title }}</p>
  @end
@end
```

`view("posts/index")` is the file `pb_hooks/views/posts/index.html` (or `.dox.html`). It finds layouts, components and
other templates in `pb_hooks/views` by their name. `@!card(...)`, or `@card(...)` with an `@end`, is `pb_hooks/views/components/card.html`. In Dart the folder
is `Registry(viewsDir: ...)`, by default `resources/views`.

`loadFiles()`, `loadString()` and `loadFS()` work as before. A template finds the other files of `loadFiles()` by their file
name, with the extension.

Values for every template, for example at the start of a hook file. Write them without a dot:

```js
$template.addGlobals({ appName: "My app" })
```

```html
<footer>{{ appName }}</footer>
```

## The syntax of PocketBase

These work as before: `{{.name}}`, `{{$x := .name}}`, `if`, `else if`, `range`, `with`, `define`, `template`, `block`,
comments, `{{-` and `-}}`, pipes, the functions of `addFuncs()`, and `raw`, `eq`, `ne`, `lt`, `le`, `gt`, `ge`, `and`, `or`,
`not`, `len` and `index`.

These give an error. Change the template:

| Not supported | Use |
| --- | --- |
| `printf`, `print`, `println`, `slice`, `js`, `html`, `urlquery`, `call` | a function of `addFuncs()` |
| `break`, `continue`, `else with`, `range` over a number | `if`, or prepare the list in the script |
| `<a href={{.url}}>`, `<input {{.attr}}>` | `<a href="{{.url}}">`, `{{if .on}}checked{{end}}` |
| `"Hi {{.name}}"` in a script | `"Hi " + {{.name}}` |
| a value in a regular expression or in `srcdoc` | |
| `{{template}}` or `{{block}}` in an attribute or script | write the value there |
| `{{if}}` parts that end in different places, like `{{if .a}}<script>{{end}}` | put the whole tag in the `{{if}}` |

Maps are in their own order in `range`, not sorted. In styles only simple values are written, like `10px` and `#fff`.
Text like `@if(...)` and `{{{` is for Dox now. Write `@@if` for the text `@if`.

## Safe values

| | `{{.name}}` | `{{ name }}` |
| --- | --- | --- |
| Text and quoted attributes | safe | safe |
| `href="..."` and other URLs | no `javascript:` | **not checked** |
| Scripts | as JSON | **not safe**, write `@json(name)` |
| Styles | only simple values | **not safe** |

The check only sees one file and the actions of PocketBase. Do not `@include` a template inside a script or an attribute.

## In a Dart app

The routes of your own app can use `view()` of Dox with files in `resources/views`. Add a `ViewProvider` to the
`providers` of `PocketConfig`. Records can be used as they are:

```dart
Route.get('/posts', (DoxRequest req) => view(req, 'posts/index', <String, dynamic>{
  'posts': PocketProvider.app.findAllRecords('posts'),
}));
```
