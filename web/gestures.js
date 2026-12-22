// Mobile Safari can allow pinch gestures despite a fixed viewport scale.
// Import this module from both HTML entry points so Vite includes it in the build.
if (navigator.maxTouchPoints > 0) {
  const blockPinch = event => event.preventDefault()
  for (const type of ['gesturestart', 'gesturechange', 'gestureend']) {
    document.addEventListener(type, blockPinch, { passive: false })
  }
}
