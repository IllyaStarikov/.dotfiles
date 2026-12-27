# Snippets

> **Type a short trigger, press a key, and fill in the fields**

[LuaSnip](https://github.com/L3MON4D3/LuaSnip) expands the snippets, most of which are in
[`src/neovim/snippets/`](../../../src/neovim/snippets/README.md). Lua, Go, Rust, CSS and many other
languages use the collection friendly-snippets instead.

`<leader>sl` lists all snippets for the current file. Close the list with `:close`.

## Using a Snippet

Type `def` in a Python file. Press `<Tab>` when it is selected in the completion menu, or `<C-l>`
without the menu, and it becomes:

```python
def function_name():
    """Brief description."""
    pass
```

The name is selected, so what you type replaces it. `<Tab>` goes on to the arguments, the return
type, the description and the body. The return type is a choice: there `<C-j>` changes from none to
`-> None`, `-> int` and others.

| Key                | In insert mode                                             |
| ------------------ | ---------------------------------------------------------- |
| `<Tab>`            | Accept the entry of the menu, or go forward in the snippet |
| `<C-l>`            | Expand the trigger before the cursor, or jump forward      |
| `<S-Tab>`, `<C-h>` | Go backward, to the field before                           |
| `<C-j>`, `<C-k>`   | Next or previous choice                                    |

The menu leaves snippets out inside comments and strings, where `<C-l>` still works. In Markdown the
menu waits for three characters, so `h2` needs `<C-l>` as well. The
[README of the snippets](../../../src/neovim/snippets/README.md#keys) says what the keys do outside
a snippet.

## Triggers

The code is what a trigger inserts, or the start of it. Empty brackets and quotes are fields.

| In any language         | Inserts                                                      |
| ----------------------- | ------------------------------------------------------------ |
| `todo`, `fixme`, `hack` | `TODO:`, `FIXME:`, `HACK:` in the comment syntax of the file |
| `todoa`                 | The first of them with your user name                        |
| `todop`                 | `TODO: [HIGH]`, or another priority                          |

Plain text has no comments, so these do nothing there. The menu does not offer them in Markdown,
LaTeX and other prose.

### Python

| In Python            | Inserts                                                      |
| -------------------- | ------------------------------------------------------------ |
| `main`, `ifmain`     | `def main():` and a call of it, `if __name__ == '__main__':` |
| `def`, `async`       | `def function_name():`, `async def function_name():`         |
| `class`              | `class MyFile:` in my_file.py, with `def __init__(self):`    |
| `method`, `property` | `def method_name(self):`, `@property`                        |
| `dataclass`, `super` | `@dataclass`, `super().__init__()`                           |
| `deco`               | A decorator with `@functools.wraps(func)`                    |
| `imp`, `from`        | `import module`, `from module import name`                   |
| `try`, `raise`       | `except Exception as e:`, `raise ValueError('message')`      |
| `with`, `path`       | `with open('file.txt') as f:`, `path = Path('.')`            |
| `csv`, `json`        | `csv.DictReader(f)` or a writer, `json.loads(json_string)`   |
| `lc`, `ge`           | `[x for x in items]`, `(x for x in items)`                   |
| `dc`                 | `{k: v for k, v in items.items()}`                           |
| `enum`, `zip`        | `in enumerate(items):`, `in zip(list1, list2):`              |
| `lambda`, `f`        | `lambda x: x`, `f'{var}'`                                    |
| `get`, `join`        | `dict.get('key', default)`, `', '.join(items)`               |
| `type`               | `var: int`, or another type                                  |
| `log`, `now`         | `logger.info('message')`, `now = datetime.now()`             |
| `test`, `assert`     | `def test_name():`, `assert condition, 'error message'`      |
| `fixture`, `param`   | `@pytest.fixture`, `@pytest.mark.parametrize`                |
| `argparse`           | `parser.add_argument('arg', help='help text')` and the rest  |

### JavaScript and TypeScript

| In JavaScript           | Inserts                                                                |
| ----------------------- | ---------------------------------------------------------------------- |
| `fn`                    | `function name() {}`, or `async function name() {}`                    |
| `af`                    | `const name = () => {}`, or `const name = async () => {}`              |
| `async`                 | `async function name() {}`, or `async () => {}`                        |
| `class`, `method`       | `class ClassName {`, `name() {}`                                       |
| `imp`, `imd`            | `import name from 'module'`, `import { } from 'module'`                |
| `exp`                   | `export default`, or `export const`                                    |
| `req`, `module`         | `const name = require('module')`, `module.exports = {}`                |
| `des`, `desa`           | `const { } = object`, `const [ ] = array`                              |
| `cl`, `ce`              | `console.log()`, `console.error()`                                     |
| `try`                   | `try {} catch (error) {`                                               |
| `prom`, `await`         | `new Promise((resolve, reject) => {})`, `const result = await promise` |
| `fetch`                 | `await fetch('url')` and `await response.json()`                       |
| `map`, `filter`         | `array.map((item) => {})`, `array.filter((item) => condition)`         |
| `reduce`                | `array.reduce((acc, item) => {`                                        |
| `if`, `ter`             | `if (condition) {}`, `condition ? true : false`                        |
| `for`                   | `for (let i = 0; i < length; i++) {}` or a loop over items             |
| `switch`                | `switch (expression) {`                                                |
| `timeout`, `interval`   | `setTimeout(() => {}, 1000)`, `setInterval(() => {}, 1000)`            |
| `jp`, `js`              | `JSON.parse()`, `JSON.stringify(, null, 2)`                            |
| `tl`                    | A template literal with `${}`                                          |
| `rfc`, `rfce`           | `const MyFile = () => {` in MyFile.jsx, and `export default MyFile`    |
| `useState`, `useEffect` | `const [state, setState] = useState()`, `useEffect(() => {}, [])`      |
| `hook`                  | `const useName = () => {`                                              |

| In TypeScript | Inserts                                  |
| ------------- | ---------------------------------------- |
| `int`, `type` | `interface Name {`, `type Name = string` |

JSX and TSX files have the JavaScript triggers too, and TSX also those of TypeScript.

### Shell

| In shell scripts     | Inserts                                                           |
| -------------------- | ----------------------------------------------------------------- |
| `shebang`, `errexit` | `#!/bin/bash`, `set -euo pipefail`                                |
| `fn`, `fnr`          | `function_name() {}`, `local result` in a function that prints it |
| `if`, `ife`          | `if [[ condition ]]; then`, the same with `else`                  |
| `iff`                | `if [[ -f file ]]; then`, or another test of a file               |
| `for`, `while`       | `for i in "$@"; do`, `while [[ condition ]]; do`                  |
| `case`, `getopts`    | `case $1 in`, `while getopts "h" opt; do`                         |
| `var`, `array`       | `VAR="value"`, `arr=(item1 item2 item3)`                          |
| `echo`, `read`       | `echo -e ""`, `read -r variable` with a prompt                    |
| `cmd`, `source`      | `$(command)`, `source file.sh`                                    |
| `exists`             | `command -v cmd`, and an error if it is missing                   |
| `redirect`, `here`   | `> file` or another redirection, `cat << EOF`                     |
| `trap`, `debug`      | `trap 'cleanup' EXIT`, `set -x`                                   |

### C and C++

| In C                 | Inserts                                                          |
| -------------------- | ---------------------------------------------------------------- |
| `main`               | `int main(int argc, char *argv[]) {`                             |
| `fn`, `sfn`          | `void function_name() {}`, `static void function_name() {}`      |
| `guard`, `inc`       | `#ifndef HEADER_H`, `#include <stdio.h>`                         |
| `def`, `td`          | `#define NAME value`, `typedef int name;`                        |
| `struct`, `enum`     | `typedef struct name {`, `typedef enum {`                        |
| `node`               | `struct node *next;` in the struct of a linked list              |
| `if`, `switch`       | `if (condition) {}`, `switch (variable) {`                       |
| `for`, `while`, `do` | `for (int i = 0; i < n; i++) {}`, `while (condition) {}`, `do {` |
| `pr`, `sc`           | `printf("%d\n", );`, `scanf("%d", &variable);`                   |
| `malloc`, `free`     | `(int *)malloc(size * sizeof(int));`, `free(ptr);`               |
| `fopen`              | `fopen("filename", "r");` with a check of the result             |
| `err`, `assert`      | `fprintf(stderr, "Error: message\n");`, `assert(condition);`     |

| In C++                    | Inserts                                                            |
| ------------------------- | ------------------------------------------------------------------ |
| `main`                    | `int main(int argc, char* argv[]) {`                               |
| `guard`, `hfile`          | `#pragma once`                                                     |
| `cppfile`                 | `#include "my_file.h"` in my_file.cpp                              |
| `class`, `struct`, `enum` | `class ClassName {`, `struct Name {`, `enum class Name {`          |
| `ctor`                    | `ClassName() : member_(value) {}`                                  |
| `ns`                      | `namespace name {`                                                 |
| `fn`, `lambda`            | `void functionName() {}`, `auto lambda = [&]() {`                  |
| `template`, `templatefn`  | `template<typename T>`, `void functionName(T value) {}`            |
| `for`                     | `for (int i = 0; i < n; ++i) {}`                                   |
| `forr`                    | `for (const auto& item : container) {}`                            |
| `if`, `switch`            | `if (condition) {}`, `switch (value) {`                            |
| `while`, `do`             | `while (condition) {}`, `do {`                                     |
| `try`, `assert`           | `catch (const std::exception& e) {`, `assert(condition);`          |
| `cout`, `cerr`            | `std::cout <<  << std::endl;`, `std::cerr <<  << std::endl;`       |
| `cin`                     | `std::cin >> ;`                                                    |
| `uptr`, `sptr`            | `std::make_unique<Type>()`, `std::make_shared<Type>()`             |
| `vec`, `map`              | `std::vector<int> vec;`, `std::map<int, int> map;`                 |
| `pair`, `tuple`           | `std::pair<int, int> p;`, `std::tuple<int, float, std::string> t;` |
| `array`, `opt`            | `std::array<Type, Size> name;`, `std::optional<Type> opt;`         |
| `container`, `tpl`        | `std::vector<int> container;`, `Container<int> name;`              |
| `mdarray`                 | `std::array<std::array<int, 3>, 5> matrix;`                        |
| `tmpl`, `fcall`           | `Template<T1, T2> instance;`, `function<Type>(args);`              |
| `cref`, `move`, `fwd`     | `const Type& param`, `std::move()`, `std::forward<T>()`            |

### Java

| In Java              | Inserts                                                             |
| -------------------- | ------------------------------------------------------------------- |
| `main`               | `public static void main(String[] args) {`                          |
| `class`, `ctor`      | `public class MyFile {`, `public MyFile() {}` in MyFile.java        |
| `interface`, `enum`  | `public interface Name {}`, `public enum Name {`                    |
| `method`             | `public void methodName() {}`                                       |
| `get`, `set`         | `public String getName() {`, `public void setName(String name) {`   |
| `equals`, `tostring` | `public boolean equals(Object obj) {`, `public String toString() {` |
| `for`                | `for (int i = 0; i < length; i++) {}`, or a loop over a list        |
| `while`, `if`        | `while (condition) {}`, `if (condition) {}`                         |
| `switch`, `try`      | `switch (variable) {`, `catch (Exception e) {`                      |
| `list`, `map`        | `= new ArrayList<>();`, `= new HashMap<>();`                        |
| `stream`, `lambda`   | `.collect(Collectors.toList());`, `() -> expression`                |
| `opt`                | `Optional<String> optional = Optional.empty();`                     |
| `sout`, `souf`       | `System.out.println();`, `System.out.printf("%s", );`               |
| `pf`, `final`        | `private String fieldName;`, `final String CONSTANT = "value";`     |
| `imp`, `package`     | `import java.util.*;`, `package com.example;`                       |
| `test`, `doc`        | `public void testMethodName() {}`, `* @return description`          |

### HTML

| In HTML                   | Inserts                                                         |
| ------------------------- | --------------------------------------------------------------- |
| `html5`                   | `<!DOCTYPE html>` and an empty page                             |
| `meta`                    | `<meta name="description" content="">`                          |
| `link`                    | `<link rel="stylesheet" href="">`                               |
| `script`                  | `<script src=""></script>`, or one with its code inside         |
| `h`, `p`                  | `<h1></h1>`, `<p></p>`                                          |
| `div`                     | `<div class="">`                                                |
| `header`, `nav`, `footer` | `<header>`, `<nav>` with a list of links, `<footer>`            |
| `section`, `article`      | `<section>`, `<article>`                                        |
| `a`, `img`                | `<a href="#">Link text</a>`, `<img src="" alt="">`              |
| `strong`, `em`            | `<strong></strong>`, `<em></em>`                                |
| `ul`, `ol`, `table`       | `<ul>`, `<ol>`, `<table>`                                       |
| `form`, `input`           | `<form action="" method="POST">`, `<input type="text" name="">` |
| `button`                  | `<button type="button">Click me</button>`                       |
| `comment`                 | `<!--  -->`                                                     |

### Markdown

| In Markdown            | Inserts                                                         |
| ---------------------- | --------------------------------------------------------------- |
| `h1`, `h2`, `h3`       | A heading: `# `, `## `, `### `                                  |
| `bold`, `italic`, `ic` | Bold text, italic text, code in the line                        |
| `link`, `img`          | `[text](url)`, `![alt](url)`                                    |
| `ref`, `def`           | `[text][ref]`, `[ref]: url "title"`                             |
| `fn`                   | `[^1]: Footnote text`                                           |
| `ul`, `ol`, `task`     | `- `, `1. `, `- [ ] `                                           |
| `quote`, `hr`          | `> `, `---`                                                     |
| `code`, `mermaid`      | A code block, a diagram                                         |
| `table`                | Two columns with a header                                       |
| `details`              | `<summary>Summary</summary>` and text that it hides             |
| `badge`                | `https://img.shields.io/badge/label-message-blue` and a link    |
| `frontmatter`          | `title: Title`, and today's date and tags                       |
| `readme`, `api`        | A README with its usual sections, the description of a function |

### LaTeX

The triggers work with and without a backslash before them.

| In LaTeX               | Inserts                                                              |
| ---------------------- | -------------------------------------------------------------------- |
| `doc`                  | `\documentclass{article}`, or another class                          |
| `article`              | `\documentclass[11pt]{article}` with a title and packages            |
| `use`                  | `\usepackage{}`                                                      |
| `sec`, `sub`, `subsub` | `\section{}`, `\subsection{}`, `\subsubsection{}`                    |
| `begin`, `frame`       | `\begin{environment}`, `\begin{frame}{Title}`                        |
| `fig`, `table`         | `\begin{figure}[htbp]`, `\begin{table}[htbp]` with caption and label |
| `eq`, `align`          | `\begin{equation}`, `\begin{align}`                                  |
| `itemize`, `enumerate` | `\begin{itemize}`, `\begin{enumerate}`                               |
| `bf`, `it`, `em`, `tt` | `\textbf{}`, `\textit{}`, `\emph{}`, `\texttt{}`                     |
| `label`, `ref`, `cite` | `\label{}`, `\ref{}`, `\cite{}`                                      |
| `frac`, `sqrt`         | `\frac{}{}`, `\sqrt{}`                                               |
| `sum`, `int`, `lim`    | `\sum_{i=1}^{n}`, `\int_{a}^{b}`, `\lim_{x \to \infty}`              |
| `inf`                  | `\infty`                                                             |

| In LaTeX                                              | Inserts the command of the same name |
| ----------------------------------------------------- | ------------------------------------ |
| `alpha`, `beta`, `gamma`, `delta`, `epsilon`, `theta` | `\alpha` and so on                   |
| `lambda`, `mu`, `pi`, `sigma`, `phi`, `omega`         | `\lambda` and so on                  |
| `pm`, `times`, `cdot`, `leq`, `geq`, `neq`            | `\pm` and so on                      |
| `approx`, `equiv`, `implies`, `iff`                   | `\approx` and so on                  |

## Creating Custom Snippets

1. `:lua require("luasnip.loaders").edit_snippet_files()` asks for a filetype and opens its file.
2. Add an entry to the table that the file returns. The
   [README of the snippets](../../../src/neovim/snippets/README.md#adding-a-snippet) has an example
   and what to watch out for.
3. Save it. LuaSnip loads the file again, and the new trigger works at once.

---

<p align="center">
  <a href="../README.md">← Back to Guides</a>
</p>
