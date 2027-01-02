// SPDX-License-Identifier: AGPL-3.0-or-later

// Until detection completes, the GPU controls contain placeholders. Returning
// no edits keeps the saved backend, solvers and tuning even if detection fails.
export function collectGpuEdits(survey, form) {
  if (!survey) return {};

  const utilization = parseInt(form.getElementById('gpu-utilization')?.value) || 80;
  const yielding = form.getElementById('gpu-yielding')?.checked ?? false;
  if (survey.gpu_backend === 'metal') {
    return {
      gpu_backend: 'mps',
      metal_config: { utilization, yielding },
      metal_solver: form.getElementById('metal-solver')?.value || null,
    };
  }

  const devices = Array.from(form.querySelectorAll('.gpu-device-toggle'), (cb) => ({
    index: parseInt(cb.dataset.index),
    enabled: cb.checked,
    utilization,
    yielding,
  }));
  return {
    gpu_backend: 'local',
    gpu_device_configs: devices,
    ...(survey.gpu_backend === 'cuda'
      ? { cuda_solver: form.getElementById('cuda-solver')?.value || null }
      : {}),
  };
}

export function imageTagForSurvey(survey, config, savedTag) {
  if (!survey) return savedTag;
  const cuda = survey.gpu_backend === 'cuda' && config.gpu_device_configs.some((d) => d.enabled);
  return cuda ? 'cuda' : 'cpu';
}
