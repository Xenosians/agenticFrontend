## Small browser helpers several views share.

proc localTimestamp*(value: cstring): cstring {.
  importjs: "((v) => { const d = new Date(v); return Number.isNaN(d.getTime()) ? v : d.toLocaleString(); })(#)".}
  ## A server time in the browser's own time zone and format.

proc shortTimestamp*(value: cstring): cstring {.importjs: """((v) => {
  const d = new Date(v);
  return Number.isNaN(d.getTime()) ? v : d.toLocaleString([], {month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit'});
})(#)""".}
  ## The same time without its year and seconds, for a narrow list.

proc downloadText*(filename, text, mimeType: cstring) {.importjs: """((name, body, type) => {
  const url = URL.createObjectURL(new Blob([body], {type}));
  const link = document.createElement('a');
  link.href = url; link.download = name; link.rel = 'noopener';
  document.body.appendChild(link); link.click(); link.remove();
  setTimeout(() => URL.revokeObjectURL(url), 0);
})(#, #, #)""".}
  ## Save text the page already holds as a file.
