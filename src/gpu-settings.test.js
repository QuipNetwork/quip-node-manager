// SPDX-License-Identifier: AGPL-3.0-or-later
import { expect, test } from 'bun:test';
import { collectGpuEdits, imageTagForSurvey } from './gpu-settings.js';

function form(enabled) {
  const fields = {
    'gpu-utilization': { value: '35' },
    'gpu-yielding': { checked: true },
    'cuda-solver': { value: 'selected-cuda' },
    'metal-solver': { value: 'selected-metal' },
  };
  return {
    getElementById: (id) => fields[id],
    querySelectorAll: () => [{ dataset: { index: '2' }, checked: enabled }],
  };
}

test('a pending survey preserves a Metal-only configuration despite placeholder controls', () => {
  const saved = {
    cpu_enabled: false,
    gpu_backend: 'mps',
    metal_config: { utilization: 5, yielding: true },
    metal_solver: 'saved-metal',
    gpu_device_configs: [],
  };
  expect({ ...saved, ...collectGpuEdits(null, form(false)) }).toEqual(saved);
});

test('without survey results, repeated saves retain CUDA devices, solver and image', () => {
  const saved = {
    gpu_backend: 'local',
    cuda_solver: 'saved-cuda',
    gpu_device_configs: [{ index: 0, enabled: true, utilization: 55, yielding: false }],
  };
  let config = saved;
  let tag = 'cuda';
  for (let i = 0; i < 2; i++) {
    config = { ...config, ...collectGpuEdits(null, form(false)) };
    tag = imageTagForSurvey(null, config, tag);
  }
  expect(config).toEqual(saved);
  expect(tag).toBe('cuda');
});

test('a completed Metal survey accepts tuning and solver edits', () => {
  const survey = { gpu_backend: 'metal' };
  const edits = collectGpuEdits(survey, form(false));
  expect(edits.gpu_backend).toBe('mps');
  expect(edits.metal_config).toEqual({ utilization: 35, yielding: true });
  expect(edits.metal_solver).toBe('selected-metal');
  expect(imageTagForSurvey(survey, edits, 'cuda')).toBe('cpu');
});

test('after CUDA detection, disabling the last device selects the CPU image', () => {
  const survey = { gpu_backend: 'cuda' };
  const edits = collectGpuEdits(survey, form(true));
  expect(edits.gpu_device_configs).toEqual([
    { index: 2, enabled: true, utilization: 35, yielding: true },
  ]);
  expect(edits.cuda_solver).toBe('selected-cuda');
  expect(imageTagForSurvey(survey, edits, 'cpu')).toBe('cuda');
  expect(imageTagForSurvey(survey, collectGpuEdits(survey, form(false)), 'cuda')).toBe('cpu');
});
