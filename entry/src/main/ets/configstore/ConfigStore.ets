/**
 * ConfigStore interface for persisting tunnel configurations.
 * Ported from ConfigStore.java.
 */

import { Config } from '../config/Config';

export interface ConfigStore {
  create(name: string, config: Config): Promise<Config>;
  delete(name: string): Promise<void>;
  enumerate(): Promise<string[]>;
  load(name: string): Promise<Config>;
  rename(oldName: string, newName: string): Promise<void>;
  save(name: string, config: Config): Promise<void>;
}