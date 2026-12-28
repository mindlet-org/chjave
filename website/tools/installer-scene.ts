// The background of the installation window, seen from a browser: the corridor of the home page, whose far end
// is Applications. tools/installer-image.mjs opens it and takes the picture.
import * as THREE from 'three';
import { GAP, GLYPHS, WIDTH } from '~/lib/glyphs';
import { color } from '~/lib/three/palette';
import { getStage } from '~/lib/three/stage';
import { createVault } from '~/lib/three/vault';
import '~/styles/global.css';

type Point = [number, number];

// In points, as in scripts/make-dmg.sh, which gives Finder the same numbers: the inside of the window when it
// opens, and the middle of the two icons.
const WINDOW: Point = [780, 480];
const APP: Point = [172, 300];
const APPLICATIONS: Point = [606, 262];
const ICON = 128;

const STEPS = 7; // squares on the way
const INSIDE = 2; // from the middle of a C to its walls, in units

/** Draws the corridor over the whole page. What is past the window shows when a person makes it bigger. */
export async function draw() {
  const stage = getStage();
  if (!stage) throw new Error('No WebGL here.');
  const { view, state } = createVault(document.body, () => new THREE.Vector2());
  const { scene, camera } = view;
  scene.environment = stage.environment;

  // The doors nearly lined up: the walls still turn, and the way stays open.
  Object.assign(state, { built: 1, turn: 1, open: 1, dive: 1, sway: 0, travel: 0.85, align: 0.86 });
  view.resize?.(...WINDOW);
  view.tick(1, 1);

  // The vanishing point goes behind Applications.
  const [width, height] = [innerWidth, innerHeight];
  camera.aspect = WINDOW[0] / WINDOW[1];
  camera.setViewOffset(...WINDOW, WINDOW[0] / 2 - APPLICATIONS[0], WINDOW[1] / 2 - APPLICATIONS[1], width, height);
  camera.updateProjectionMatrix();
  camera.updateMatrixWorld();

  // Three sizes a point by the height of the canvas, not by that of the window.
  scene.traverse((node) => {
    if (node instanceof THREE.Points) node.material.size *= WINDOW[1] / height;
  });

  /** The place in the scene behind a point of the picture, at a distance from the eye. */
  const behind = ([x, y]: Point, distance: number) => {
    const ray = new THREE.Vector3((x / width) * 2 - 1, 1 - (y / height) * 2, 0.5).unproject(camera).sub(camera.position);
    return ray.multiplyScalar(-distance / ray.z).add(camera.position);
  };

  // The icon of the app is violet, like the wall: a lamp lights the wall behind it.
  const unit = (2 * Math.tan(THREE.MathUtils.degToRad(camera.fov) / 2)) / WINDOW[1];
  const lamp = new THREE.PointLight(color('violet-100'), 2, 12, 1.6);
  lamp.position.copy(behind(APP, INSIDE / ((APPLICATIONS[0] - APP[0]) * unit)));
  lamp.position.x += 0.5;
  scene.add(lamp);

  // The square of the sign goes from the app to the far end of the corridor.
  const from = behind([APP[0] + ICON / 2 + 26, APP[1]], 3.8);
  const to = behind([APPLICATIONS[0] - ICON / 2 - 14, APPLICATIONS[1]], 9.5);
  const square = new THREE.PlaneGeometry(0.22, 0.22);
  for (let i = 0; i < STEPS; i++) {
    const tint = color('lavande').lerp(color('lait'), i / (STEPS - 1));
    const step = new THREE.Mesh(square, new THREE.MeshBasicMaterial({ color: tint, fog: false, depthTest: false, transparent: true }));
    step.position.lerpVectors(from, to, i / (STEPS - 1));
    scene.add(step);
  }

  const { renderer } = stage;
  renderer.setPixelRatio(devicePixelRatio);
  renderer.setSize(width, height);
  renderer.render(scene, camera);
  // The canvas is empty once shown: the page keeps a picture of it.
  const picture = new Image(width, height);
  picture.src = renderer.domElement.toDataURL();
  await picture.decode();
  document.body.append(picture, words());
  await document.fonts.load('560 40px Inter');
}

function words() {
  let x = 0;
  const letters = GLYPHS.map((g) => {
    const d = g.contours.map((c) => 'M' + c.map(([a, b]) => `${a + x} ${b}`).join('L') + 'Z').join('');
    x += g.width + GAP;
    return d;
  });
  // Finder writes the names under the icons in black, or in white when the Mac is in dark mode, and does not look
  // at the background. This violet is the only depth where both read: 4.6:1.
  const plate = ([left, top]: Point) =>
    `<i style="position:absolute;left:${left - 54}px;top:${top + ICON / 2 + 7}px;width:108px;height:24px;background:#7B61DC"></i>`;
  const layer = document.createElement('div');
  layer.className = 'myrte';
  layer.style.cssText = 'position:absolute;inset:0;background:none';
  layer.innerHTML = `
    <svg viewBox="0 0 ${WIDTH} 8" style="position:absolute;left:40px;top:36px;width:100px">
      <path d="${letters.join('')}" fill="var(--lait)" fill-rule="evenodd" /><rect x="3" y="3" width="2" height="2" fill="var(--lavande)" />
    </svg>
    <h1 style="position:absolute;left:38px;top:72px;font-size:40px;line-height:1">Glisse Chjave<br />dans Applications<i class="dot"></i></h1>
    ${plate(APP)}${plate(APPLICATIONS)}`;
  return layer;
}
