import { zxcvbn, zxcvbnOptions } from '@zxcvbn-ts/core';
import * as zxcvbnCommon from '@zxcvbn-ts/language-common';
import * as zxcvbnEn from '@zxcvbn-ts/language-en';

zxcvbnOptions.setOptions({
  dictionary: {
    ...zxcvbnCommon.dictionary,
    ...zxcvbnEn.dictionary,
  },
  graphs: zxcvbnCommon.adjacencyGraphs,
  translations: zxcvbnEn.translations,
});

export interface StrengthEstimate {
  score: 0 | 1 | 2 | 3 | 4;
  crackTimeDisplay: string;
}

export function evaluatePasswordStrength(password: string): StrengthEstimate {
  if (!password) {
    return { score: 0, crackTimeDisplay: '< 1s' };
  }
  const res = zxcvbn(password);
  const clamped = Math.max(0, Math.min(4, res.score)) as 0 | 1 | 2 | 3 | 4;
  return {
    score: clamped,
    crackTimeDisplay: String(
      res.crackTimesDisplay.offlineSlowHashing1e4PerSecond,
    ),
  };
}
