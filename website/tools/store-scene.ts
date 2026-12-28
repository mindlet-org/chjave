// The key of Chjave in its corridor, for the App Store. tools/store-images.mjs opens it and takes the picture.
import * as THREE from 'three';
import { buildKey } from '~/lib/three/key';
import { color } from '~/lib/three/palette';
import { getStage } from '~/lib/three/stage';
import { createVault } from '~/lib/three/vault';
import '~/styles/global.css';

export interface Shot {
  /** The corridor of the website behind, or the night. */
  corridor: boolean;
  /** How far the doors are lined up: 0 in a spiral, 1 all on the right. */
  align: number;
  travel: number;
  yaw: number;
  pitch: number;
  roll: number;
  /** Units of the key for the height of the picture. */
  span: number;
  x: number;
  y: number;
  /** How dark the corridor is behind the key, 0 to 1. */
  shade: number;
  /** The corridor alone, behind the iPhone. */
  empty?: boolean;
}

/** The night falls on the corridor behind the key, not on its lit doors. */
function shade(renderer: THREE.WebGLRenderer, strength: number) {
  const material = new THREE.ShaderMaterial({
    transparent: true, depthTest: false, depthWrite: false,
    uniforms: { tint: { value: color('violet-950') }, strength: { value: strength } },
    vertexShader: 'varying vec2 at; void main() { at = position.xy; gl_Position = vec4(position.xy, 0.0, 1.0); }',
    fragmentShader: `
      uniform vec3 tint; uniform float strength; varying vec2 at;
      void main() {
        float d = length(at * vec2(1.15, 0.8) + vec2(0.1, 0.0));
        gl_FragColor = vec4(tint, strength * (1.0 - smoothstep(0.1, 1.0, d)));
        #include <colorspace_fragment>
      }`,
  });
  const scene = new THREE.Scene();
  scene.add(new THREE.Mesh(new THREE.PlaneGeometry(2, 2), material));
  renderer.render(scene, new THREE.Camera());
}

export async function draw(shot: Shot) {
  const stage = getStage();
  if (!stage) throw new Error('No WebGL here.');
  const { renderer } = stage;
  const [width, height] = [innerWidth, innerHeight];
  renderer.setPixelRatio(devicePixelRatio);
  renderer.setSize(width, height);
  renderer.autoClear = false;
  renderer.clear();

  if (shot.corridor) {
    const { view, state } = createVault(document.body, () => new THREE.Vector2());
    view.scene.environment = stage.environment;
    Object.assign(state, { built: 1, turn: 1, open: 1, dive: 1, sway: 0, travel: shot.travel, align: shot.align });
    view.resize?.(width, height);
    view.tick(1, 1);
    view.camera.aspect = width / height;
    view.camera.updateProjectionMatrix();
    // A long gradient on a large picture shows its steps: the dither hides them.
    view.scene.traverse((object) => {
      if (object instanceof THREE.Mesh) for (const material of [object.material].flat()) material.dithering = true;
    });
    renderer.render(view.scene, view.camera);
    renderer.clearDepth();
    shade(renderer, shot.shade);
  }

  if (!shot.empty) drawKey(shot, stage.environment, renderer, width / height);

  const picture = new Image(width, height);
  picture.src = renderer.domElement.toDataURL();
  await picture.decode();
  document.body.replaceChildren(picture);
  document.body.style.margin = '0';
}

/** The key has its own light: it stands in front, sharp and clear. */
function drawKey(shot: Shot, environment: THREE.Texture, renderer: THREE.WebGLRenderer, aspect: number) {
  const scene = new THREE.Scene();
  scene.environment = environment;
  if (!shot.corridor) scene.background = color('nuit');
  const key = buildKey();
  key.pose(1);
  // The violet of the walls is behind it: the secret takes the pale one.
  if (shot.corridor) {
    key.violet.color = color('violet-300');
    key.violet.emissive = color('violet-500');
    key.violet.emissiveIntensity = 0.32;
  }
  key.group.position.z = 5.6;
  const plate = new THREE.Group();
  plate.add(key.group);
  plate.rotation.set(shot.pitch, shot.yaw, shot.roll, 'ZXY');
  plate.position.set(shot.x, shot.y, 0);
  scene.add(plate);
  const sun = new THREE.DirectionalLight(0xffffff, 2);
  sun.position.set(-8, 14, 18);
  sun.castShadow = true;
  sun.shadow.mapSize.set(4096, 4096);
  sun.shadow.bias = -0.0008;
  sun.shadow.normalBias = 0.03;
  Object.assign(sun.shadow.camera, { left: -18, right: 18, top: 18, bottom: -18, near: 1, far: 70 });
  const rim = new THREE.DirectionalLight(color('lavande'), 2.4);
  rim.position.set(14, -4, -8);
  scene.add(sun, rim);
  const distance = 42;
  const camera = new THREE.PerspectiveCamera(THREE.MathUtils.radToDeg(2 * Math.atan(shot.span / 2 / distance)), aspect, 1, 200);
  camera.position.z = distance;
  renderer.render(scene, camera);
}
