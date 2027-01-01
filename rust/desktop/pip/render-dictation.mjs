// Artwork only. Run with node render-dictation.mjs <Figure Studio dir> <headless Chromium>.
// The studio supplies src/pip.js, Three.js and esbuild. No web runtime ships with Bobnevis.
import { execFileSync } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";

function render(T, buildPip, full) {
  const [width, height] = full ? [192, 288] : [160, 128];
  const atlas = document.createElement("canvas");
  atlas.width = width * 4;
  atlas.height = height * 8;
  const ctx = atlas.getContext("2d");
  ctx.imageSmoothingQuality = "high";
  const renderer = new T.WebGLRenderer({ alpha: true, antialias: true });
  renderer.setSize(width * 3, height * 3);
  renderer.shadowMap.enabled = true;
  const scene = new T.Scene();
  scene.add(new T.HemisphereLight(0xfffaff, 0xb6b8eb, 1.8));
  const key = new T.DirectionalLight(0xfff3e7, 2.2);
  key.position.set(-3, 6, 5);
  key.castShadow = true;
  key.shadow.mapSize.set(1024, 1024);
  key.shadow.normalBias = 0.018;
  const rim = new T.DirectionalLight(0xaccaff, 2.6);
  rim.position.set(4, 3, -4);
  scene.add(key, rim);
  const { root, head } = buildPip({ slump: 0.46 });
  scene.add(root);
  root.traverse(part => {
    if (part.isMesh) part.castShadow = part.receiveShadow = true;
  });
  const camera = full
    ? new T.OrthographicCamera(-1.41, 1.03, 1.83, -1.83, 0.1, 30)
    : new T.OrthographicCamera(-1.215, 0.935, 0.71, -1.01, 0.1, 30);
  const center = full ? new T.Vector3(0, 1.69, 0) : head.getWorldPosition(new T.Vector3());
  camera.position.copy(center).add(new T.Vector3(5.05, 0.45, 7));
  camera.lookAt(center);

  // The profile folds back inside the bill to form a rounded lip and dark throat.
  // The tip flares early, then narrows a little as the neck stretches.
  function bill(t) {
    const open = T.MathUtils.smoothstep(t, 0, 0.42);
    const length = 0.84 + 0.69 * t;
    const lip = 0.067 + 0.18 * open - 0.05 * t;
    const profile = [
      [0.19, 0.44], [0.25, 0.53], [0.275 - 0.06 * open, 0.61],
      [0.22 - 0.06 * open, 0.73 + 0.16 * t],
      [0.14, length - 0.09], [lip, length - 0.045],
      [lip * 1.03, length - 0.02], [lip * 0.94, length],
      [lip * 0.74, length - 0.005], [lip * 0.57, length - 0.044],
      [0, length - 0.13],
    ];
    const shape = new T.LatheGeometry(profile.map(p => new T.Vector2(...p)), 28);
    shape.rotateX(Math.PI / 2);
    const pos = shape.attributes.position;
    const colors = [];
    for (let i = 0; i < pos.count; i++) {
      const x = pos.getX(i), y = pos.getY(i), z = pos.getZ(i);
      const flatten = (1 - open) * T.MathUtils.smoothstep(z, 0.52, 0.83);
      pos.setY(i, y * (0.62 + 0.36 * open - 0.43 * flatten)
        - 0.09 - 1.24 * x * x * (1 - open));
      const ring = i % profile.length;
      const color = ring >= 9 ? 0x632419 : ring === 8 ? 0xc45327 : 0xf58945;
      colors.push(...new T.Color(color).toArray());
    }
    shape.setAttribute("color", new T.Float32BufferAttribute(colors, 3));
    shape.computeVertexNormals();
    return shape;
  }
  const beak = new T.Mesh(bill(0), new T.MeshStandardMaterial({vertexColors:true, roughness:0.84}));
  beak.castShadow = beak.receiveShadow = true;
  head.add(beak);
  const pitch = head.rotation.x;
  for (let i = 0; i < 16; i++) {
    const t = i / 15;
    head.rotation.x = pitch - 0.1 * t;
    head.rotation.y = 0.07 - 0.20 * t;
    for (const part of ["Upper bill", "Lower bill"]) head.getObjectByName(part).visible = !i;
    beak.visible = i > 0;
    beak.geometry.dispose();
    beak.geometry = bill(t);
    renderer.render(scene, camera);
    const x = (i % 4) * width, y = Math.floor(i / 4) * height;
    ctx.drawImage(renderer.domElement, x, y, width, height);
    ctx.save();
    ctx.translate(x + width, y + 4 * height);
    ctx.scale(-1, 1);
    ctx.drawImage(renderer.domElement, 0, 0, width, height);
    ctx.restore();
  }
  const output = document.createElement("div");
  output.textContent = atlas.toDataURL();
  document.body.append(output);
  renderer.dispose();
}

const studio = resolve(process.argv[2]);
const { buildSync } = createRequire(join(studio, "package.json"))("esbuild");
const bundle = buildSync({
  stdin: { resolveDir: studio, contents:
    `import * as T from "three"; import {buildPip} from "./src/pip.js"; for (const full of [false, true]) (${render})(T, buildPip, full)` },
  bundle: true, write: false,
});
const dir = mkdtempSync(join(tmpdir(), "pip-"));
try {
  writeFileSync(join(dir, "render.js"), bundle.outputFiles[0].contents);
  const html = join(dir, "render.html");
  writeFileSync(html, '<body><script src="render.js"></script></body>');
  const dom = execFileSync(process.argv[3], ["--headless", "--enable-unsafe-swiftshader",
    "--dump-dom", pathToFileURL(html).href], {encoding:"utf8", maxBuffer: 8 << 20});
  const images = [...dom.matchAll(/data:image\/png;base64,([\w+/=]+)/g)];
  if (images.length !== 2) throw Error("Pip render failed");
  for (const [i, name] of ["dictation.png", "recording.png"].entries()) {
    writeFileSync(new URL(name, import.meta.url), Buffer.from(images[i][1], "base64"));
  }
} finally {
  rmSync(dir, {recursive:true, force:true});
}
