// Append strings as text nodes, including untrusted journal and summary text.
export function el(tag, className = '', ...children) {
  const node = document.createElement(tag)
  node.className = className
  node.append(...children)
  return node
}

export function icon(path) {
  const svg = document.createElementNS('http://www.w3.org/2000/svg','svg')
  svg.setAttribute('viewBox','0 0 24 24')
  svg.setAttribute('aria-hidden','true')
  const line = document.createElementNS(svg.namespaceURI,'path')
  line.setAttribute('d',path)
  svg.append(line)
  return svg
}
