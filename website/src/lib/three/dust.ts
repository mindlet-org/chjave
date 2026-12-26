// Dust in the air: small squares that hang between the eye and the scene, and give it its depth.
import * as THREE from 'three';
import { color } from './palette';

export function createDust(count: number, [width, height, depth]: [number, number, number], size: number, opacity = 0.5) {
  const at = new Float32Array(count * 3);
  const home = Array.from({ length: count }, () => ({
    x: (Math.random() - 0.5) * width,
    y: (Math.random() - 0.5) * height,
    z: Math.random() * depth,
    pace: 0.4 + Math.random(),
    phase: Math.random() * Math.PI * 2,
  }));
  const geometry = new THREE.BufferGeometry();
  geometry.setAttribute('position', new THREE.BufferAttribute(at, 3));
  // A point without an image is a square: the shape of the brand.
  const material = new THREE.PointsMaterial({ color: color('lavande'), size, transparent: true, opacity, depthWrite: false });
  const points = new THREE.Points(geometry, material);
  points.frustumCulled = false;

  /** `forward`: how far the eye has gone. The dust that passes behind it comes back at the far end. */
  function drift(time: number, forward = 0) {
    home.forEach((p, i) => {
      at[i * 3] = p.x + Math.sin(time * 0.17 * p.pace + p.phase) * width * 0.03;
      at[i * 3 + 1] = p.y + Math.sin(time * 0.13 * p.pace + p.phase * 2) * height * 0.04;
      at[i * 3 + 2] = ((p.z + forward + time * 0.12 * p.pace) % depth) - depth;
    });
    geometry.attributes.position.needsUpdate = true;
  }
  return { points, material, drift };
}
