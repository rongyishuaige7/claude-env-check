import { zh } from './zh.mjs';
import { en } from './en.mjs';

export function getMessages(lang = 'zh') {
  return lang === 'en' ? en : zh;
}
