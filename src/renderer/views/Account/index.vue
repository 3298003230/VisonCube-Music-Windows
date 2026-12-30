<template>
  <main :class="[$style.page, !authUser && isWin ? $style.compactPage : '']">
    <div v-if="!authUser && isWin" :class="$style.windowBar">
      <div :class="$style.windowDrag" />
      <button type="button" :class="$style.windowButton" :aria-label="$t('min')" :title="$t('min')" @click="minWindow">
        <svg width="13" height="13" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" aria-hidden="true">
          <line x1="3.5" y1="8.5" x2="12.5" y2="8.5" />
        </svg>
      </button>
      <button type="button" :class="[$style.windowButton, $style.windowCloseButton]" :aria-label="$t('close')" :title="$t('close')" @click="closeWindow">
        <svg width="13" height="13" viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" aria-hidden="true">
          <line x1="4" y1="4" x2="12" y2="12" />
          <line x1="12" y1="4" x2="4" y2="12" />
        </svg>
      </button>
    </div>

    <section v-if="!authReady" :class="$style.panel">
      <p :class="$style.loadingState">{{ $t('account__loading') }}</p>
    </section>

    <section v-else-if="!authUser" :class="[$style.panel, $style.authPanel]">
      <div :class="$style.authGlow" aria-hidden="true" />
      <div :class="$style.brand">
        <div :class="$style.wordmark" aria-label="VisonCube Music">
          <span :class="$style.wordmarkMain">Vison</span><span :class="$style.wordmarkAccent">Cube</span>
        </div>
        <div :class="$style.wordmarkSub">
          <span :class="$style.wordmarkRuleLeft" aria-hidden="true" />
          <span :class="$style.wordmarkMusic">MUSIC</span>
          <span :class="$style.wordmarkRuleRight" aria-hidden="true" />
        </div>
        <h1 :class="$style.authTitle">{{ isRegister ? $t('account__register_title') : $t('account__login_title') }}</h1>
      </div>

      <div :class="$style.tabs" role="tablist">
        <button type="button" :class="{[$style.activeTab]: !isRegister}" role="tab" :aria-selected="!isRegister" @click="switchMode(false)">
          {{ $t('account__login_tab') }}
        </button>
        <button type="button" :class="{[$style.activeTab]: isRegister}" role="tab" :aria-selected="isRegister" @click="switchMode(true)">
          {{ $t('account__register_tab') }}
        </button>
      </div>

      <form :class="$style.form" @submit.prevent="handleSubmit">
        <label :class="$style.field">
          <span :class="$style.fieldLabel">{{ $t('account__username') }}</span>
          <div :class="$style.inputShell">
            <svg :class="$style.inputIcon" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
              <circle cx="12" cy="8" r="4" />
              <path d="M5 20a7 7 0 0 1 14 0" />
            </svg>
            <input v-model="form.username" autocomplete="username" required :placeholder="$t('account__username_placeholder')">
          </div>
        </label>

        <label v-if="isRegister" :class="$style.field">
          <span :class="$style.fieldLabel">{{ $t('account__email') }}</span>
          <div :class="$style.inputShell">
            <svg :class="$style.inputIcon" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
              <rect x="3" y="5" width="18" height="14" rx="2.5" />
              <path d="M4 7l8 6 8-6" />
            </svg>
            <input v-model="form.email" type="email" autocomplete="email" required :placeholder="$t('account__email_placeholder')">
          </div>
        </label>

        <label :class="$style.field">
          <span :class="$style.fieldLabel">{{ $t('account__password') }}</span>
          <div :class="$style.inputShell">
            <svg :class="$style.inputIcon" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
              <rect x="4" y="11" width="16" height="10" rx="2.5" />
              <path d="M8 11V7a4 4 0 0 1 8 0v4" />
            </svg>
            <input v-model="form.password" :type="showPassword ? 'text' : 'password'" :autocomplete="isRegister ? 'new-password' : 'current-password'" required :placeholder="$t('account__password_placeholder')">
            <button
              type="button"
              :class="$style.eyeButton"
              :aria-label="showPassword ? $t('account__hide_password') : $t('account__show_password')"
              :aria-pressed="showPassword"
              :title="showPassword ? $t('account__hide_password') : $t('account__show_password')"
              @click="showPassword = !showPassword"
            >
              <svg v-if="showPassword" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                <path d="M3 3l18 18" />
                <path d="M10.6 10.6a3 3 0 0 0 4.2 4.2" />
                <path d="M9.9 5.2A10.7 10.7 0 0 1 12 5c6.5 0 10 7 10 7a17.4 17.4 0 0 1-3.1 4.1" />
                <path d="M6.6 6.6C3.7 8.6 2 12 2 12s3.5 7 10 7a10.4 10.4 0 0 0 5.4-1.5" />
              </svg>
              <svg v-else width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                <path d="M2 12s3.5-6 10-6 10 6 10 6-3.5 6-10 6-10-6-10-6z" />
                <circle cx="12" cy="12" r="3" />
              </svg>
            </button>
          </div>
        </label>

        <label v-if="isRegister" :class="$style.field">
          <span :class="$style.fieldLabel">{{ $t('account__password_confirm') }}</span>
          <div :class="$style.inputShell">
            <svg :class="$style.inputIcon" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
              <path d="M12 3l7 3v5c0 5-3.2 8.4-7 10-3.8-1.6-7-5-7-10V6l7-3z" />
              <path d="M9.5 12.2l1.8 1.8 3.5-3.8" />
            </svg>
            <input v-model="form.confirmPassword" :type="showConfirmPassword ? 'text' : 'password'" autocomplete="new-password" required :placeholder="$t('account__password_confirm_placeholder')">
            <button
              type="button"
              :class="$style.eyeButton"
              :aria-label="showConfirmPassword ? $t('account__hide_password') : $t('account__show_password')"
              :aria-pressed="showConfirmPassword"
              :title="showConfirmPassword ? $t('account__hide_password') : $t('account__show_password')"
              @click="showConfirmPassword = !showConfirmPassword"
            >
              <svg v-if="showConfirmPassword" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                <path d="M3 3l18 18" />
                <path d="M10.6 10.6a3 3 0 0 0 4.2 4.2" />
                <path d="M9.9 5.2A10.7 10.7 0 0 1 12 5c6.5 0 10 7 10 7a17.4 17.4 0 0 1-3.1 4.1" />
                <path d="M6.6 6.6C3.7 8.6 2 12 2 12s3.5 7 10 7a10.4 10.4 0 0 0 5.4-1.5" />
              </svg>
              <svg v-else width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                <path d="M2 12s3.5-6 10-6 10 6 10 6-3.5 6-10 6-10-6-10-6z" />
                <circle cx="12" cy="12" r="3" />
              </svg>
            </button>
          </div>
        </label>

        <p v-if="errorMessage" :class="$style.error" role="alert">
          <svg :class="$style.errorIcon" width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true">
            <circle cx="12" cy="12" r="9" />
            <line x1="12" y1="8" x2="12" y2="12.5" />
            <circle cx="12" cy="16" r="0.8" fill="currentColor" />
          </svg>
          <span>{{ errorMessage }}</span>
        </p>

        <button type="submit" :class="[$style.primaryButton, $style.submitButton]" :disabled="submitting">
          {{ submitting ? $t('account__loading') : (isRegister ? $t('account__register_action') : $t('account__login_action')) }}
        </button>
      </form>
    </section>

    <section v-else :class="$style.panel">
      <div :class="$style.pageHeader">
        <div>
          <p :class="$style.eyebrow">{{ $t('account__center_label') }}</p>
          <h1 :class="$style.centerTitle">{{ $t('account__center_title') }}</h1>
        </div>
        <div :class="$style.avatar">{{ avatarText }}</div>
      </div>

      <div :class="$style.summary">
        <strong>{{ user.username }}</strong>
        <span>{{ user.email || $t('account__email_unbound') }}</span>
      </div>

      <dl :class="$style.details">
        <div>
          <dt>{{ $t('account__role') }}</dt>
          <dd>{{ user.role || $t('account__role_user') }}</dd>
        </div>
        <div>
          <dt>{{ $t('account__email_status') }}</dt>
          <dd :class="user.email_verified_at ? $style.success : $style.warning">
            {{ user.email_verified_at ? $t('account__email_verified') : $t('account__email_unverified') }}
          </dd>
        </div>
      </dl>

      <div :class="$style.syncSection">
        <h2>{{ $t('account__sync_title') }}</h2>
        <p :class="$style.syncStatus">{{ syncStatusText }}</p>
        <p v-if="lastSyncText" :class="$style.syncMeta">{{ lastSyncText }}</p>
        <p v-if="musicCloudSyncStatus.error" :class="$style.syncMeta">{{ musicCloudSyncStatus.error }}</p>
        <div v-if="musicCloudSyncStatus.phase === 'conflict'" :class="$style.syncActions">
          <button type="button" :class="$style.secondaryButton" :disabled="syncBusy" @click="resolveSyncConflict('local')">
            {{ $t('account__sync_keep_local') }}
          </button>
          <button type="button" :class="$style.primaryButton" :disabled="syncBusy" @click="resolveSyncConflict('remote')">
            {{ $t('account__sync_use_cloud') }}
          </button>
        </div>
        <div v-else-if="musicCloudSyncStatus.phase !== 'success'" :class="$style.syncActions">
          <button type="button" :class="$style.secondaryButton" :disabled="syncBusy" @click="retrySync">
            {{ $t('account__sync_retry') }}
          </button>
        </div>
      </div>

      <p v-if="errorMessage" :class="$style.error" role="alert">
        <svg :class="$style.errorIcon" width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true">
          <circle cx="12" cy="12" r="9" />
          <line x1="12" y1="8" x2="12" y2="12.5" />
          <circle cx="12" cy="16" r="0.8" fill="currentColor" />
        </svg>
        <span>{{ errorMessage }}</span>
      </p>
      <div :class="$style.actions">
        <button type="button" :class="$style.primaryButton" @click="goToPassword">{{ $t('account__change_password') }}</button>
        <button type="button" :class="$style.secondaryButton" :disabled="submitting" @click="handleSignOut">{{ $t('account__sign_out') }}</button>
      </div>
    </section>
  </main>
</template>

<script setup lang="ts">
import { computed, reactive, ref } from '@common/utils/vueTools'
import { useRouter } from '@common/utils/vueRouter'
import { useI18n } from '@renderer/plugins/i18n'
import { AuthApiError } from '@renderer/features/auth/api'
import { authReady, authUser, login, register, signOut } from '@renderer/features/auth/state'
import type { AuthUser } from '@renderer/features/auth/models'
import {
  musicCloudSyncStatus,
  resolveMusicPlaylistConflicts,
  syncMusicCloudNow,
} from '@renderer/features/musicSync'
import { isWin } from '@common/utils'
import { closeWindow, minWindow } from '@renderer/utils/ipc'

const router = useRouter()
const t = useI18n()
const isRegister = ref(false)
const submitting = ref(false)
const errorMessage = ref('')
const showPassword = ref(false)
const showConfirmPassword = ref(false)
const form = reactive({ username: '', email: '', password: '', confirmPassword: '' })

const user = computed<AuthUser>(() => authUser.value!)
const avatarText = computed(() => authUser.value?.username.slice(0, 1).toUpperCase() ?? '?')
const syncBusy = computed(() => musicCloudSyncStatus.value.phase === 'syncing')
const syncStatusText = computed(() => {
  switch (musicCloudSyncStatus.value.phase) {
    case 'syncing': return t('account__sync_syncing')
    case 'success': return t('account__sync_success')
    case 'partial': return t('account__sync_partial')
    case 'error': return t('account__sync_error')
    case 'conflict': return t('account__sync_conflict', { num: musicCloudSyncStatus.value.conflictCount })
    default: return t('account__sync_idle')
  }
})
const lastSyncText = computed(() => musicCloudSyncStatus.value.lastSuccessAt
  ? t('account__sync_last', { time: new Date(musicCloudSyncStatus.value.lastSuccessAt).toLocaleString() })
  : '')

const getErrorMessage = (error: unknown) => error instanceof AuthApiError ? error.message : t('account__unknown_error')

const switchMode = (registerMode: boolean) => {
  if (isRegister.value == registerMode) return
  isRegister.value = registerMode
  errorMessage.value = ''
  showPassword.value = false
  showConfirmPassword.value = false
}

const handleSubmit = async() => {
  errorMessage.value = ''
  if (isRegister.value && form.password !== form.confirmPassword) {
    errorMessage.value = t('account__password_mismatch')
    return
  }
  submitting.value = true
  try {
    if (isRegister.value) {
      await register({ username: form.username.trim(), email: form.email.trim(), password: form.password })
    } else {
      await login({ username: form.username.trim(), password: form.password })
    }
    form.password = ''
    form.confirmPassword = ''
    showPassword.value = false
    showConfirmPassword.value = false
    if (router.currentRoute.value.path != '/search') {
      await router.replace('/search')
    }
  } catch (error) {
    errorMessage.value = getErrorMessage(error)
  } finally {
    submitting.value = false
  }
}

const goToPassword = () => {
  void router.push('/account/password')
}

const retrySync = () => {
  void syncMusicCloudNow()
}

const resolveSyncConflict = (strategy: 'local' | 'remote') => {
  void resolveMusicPlaylistConflicts(strategy)
}

const handleSignOut = async() => {
  submitting.value = true
  errorMessage.value = ''
  await signOut()
  submitting.value = false
}
</script>

<style lang="less" module>
@import '@renderer/assets/styles/layout.less';

@auth-radius: 12px;
@auth-serif: 'Bodoni MT', 'Didot', 'Palatino Linotype', 'Book Antiqua', 'Georgia', 'Times New Roman', serif;

.page {
  position: relative;
  height: 100%;
  overflow: auto;
  display: flex;
  align-items: center;
  justify-content: center;
  padding: 24px;
  box-sizing: border-box;
  background: var(--color-app-background);
}

.panel {
  position: relative;
  width: min(100%, 560px);
  padding: 28px 32px 32px;
  border-radius: 16px;
  background: var(--color-content-background);
  border: 1px solid var(--color-primary-alpha-800);
  box-shadow: 0 14px 36px rgba(0, 0, 0, .1);
  box-sizing: border-box;
  overflow: hidden;
}

.authPanel {
  width: min(100%, 440px);
  padding: 20px 32px 28px;
}

.authGlow {
  position: absolute;
  top: -46px;
  left: 0;
  right: 0;
  height: 180px;
  pointer-events: none;
  background: radial-gradient(ellipse 85% 70% at 50% 0%, var(--color-primary-alpha-800), transparent 72%);
}

.brand, .pageHeader {
  position: relative;
  z-index: 1;
  display: flex;
  align-items: center;
  gap: 14px;
}

.brand {
  flex-direction: column;
  gap: 6px;
  text-align: center;
}

.wordmark {
  font-family: @auth-serif;
  font-size: 34px;
  line-height: 1.08;
  letter-spacing: .04em;
  user-select: none;
}

.wordmarkMain {
  color: var(--color-font);
  font-weight: 400;
}

.wordmarkAccent {
  color: var(--color-primary);
  background: linear-gradient(135deg, var(--color-primary), var(--color-primary-dark-100));
  -webkit-background-clip: text;
  -webkit-text-fill-color: transparent;
  font-weight: 600;
  font-style: italic;
  padding-right: 2px;
}

.wordmarkSub {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 10px;
  margin-top: 2px;
}

.wordmarkRuleLeft, .wordmarkRuleRight {
  display: inline-block;
  width: 24px;
  height: 1px;
}

.wordmarkRuleLeft {
  background: linear-gradient(90deg, transparent, var(--color-primary));
}

.wordmarkRuleRight {
  background: linear-gradient(90deg, var(--color-primary), transparent);
}

.wordmarkMusic {
  font-family: @auth-serif;
  font-size: 11px;
  letter-spacing: .36em;
  color: var(--color-font-label);
  padding-left: .36em;
}

.authTitle {
  margin: 6px 0 0;
  font-size: 13px;
  font-weight: 400;
  color: var(--color-font-label);
}

.eyebrow {
  margin: 0 0 4px;
  color: var(--color-primary);
  font-size: 12px;
  letter-spacing: .04em;
}

.centerTitle {
  margin: 0;
  font-size: 22px;
  font-weight: 600;
}

.tabs {
  position: relative;
  z-index: 1;
  display: flex;
  gap: 4px;
  margin: 20px 0 18px;
  padding: 4px;
  border-radius: 999px;
  background: var(--color-primary-alpha-900);
}

.tabs button {
  position: relative;
  flex: 1;
  border: 0;
  border-radius: 999px;
  padding: 8px 12px;
  color: var(--color-font-label);
  background: transparent;
  cursor: pointer;
  font-size: 13px;
  font-weight: 500;
  transition: background-color .22s ease, color .22s ease, box-shadow .22s ease;
}

.tabs button.activeTab {
  color: var(--color-primary);
  font-weight: 600;
  background: var(--color-content-background);
  box-shadow: 0 2px 8px rgba(0, 0, 0, .08);
}

.form {
  position: relative;
  z-index: 1;
  display: grid;
  gap: 13px;
}

.field {
  display: grid;
  gap: 6px;
}

.fieldLabel {
  color: var(--color-font-label);
  font-size: 12px;
  font-weight: 500;
  padding-left: 3px;
}

.inputShell {
  display: flex;
  align-items: center;
  gap: 10px;
  min-height: 44px;
  padding: 0 12px 0 13px;
  border: 1px solid var(--color-primary-alpha-700);
  border-radius: @auth-radius;
  background: var(--color-primary-alpha-900);
  box-sizing: border-box;
  transition: border-color .2s ease, box-shadow .2s ease, background-color .2s ease;

  &:focus-within {
    border-color: var(--color-primary);
    background: var(--color-content-background);
    box-shadow: 0 0 0 3px var(--color-primary-alpha-800);
  }

  input {
    width: 100%;
    min-width: 0;
    height: 42px;
    border: 0;
    padding: 0;
    color: var(--color-font);
    background: transparent;
    outline: none;
    font-size: 14px;
    box-sizing: border-box;
  }
}

.inputIcon {
  flex: none;
  color: var(--color-font-label);
  opacity: .85;
}

.eyeButton {
  flex: none;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 28px;
  height: 28px;
  border: 0;
  border-radius: 8px;
  padding: 0;
  color: var(--color-font-label);
  background: transparent;
  cursor: pointer;
  opacity: .75;
  transition: opacity .16s ease, background-color .16s ease, color .16s ease;

  &:hover {
    opacity: 1;
    color: var(--color-font);
    background: var(--color-primary-alpha-900);
  }
}

.primaryButton, .secondaryButton {
  min-height: 42px;
  border: 0;
  border-radius: @auth-radius;
  padding: 0 20px;
  cursor: pointer;
  font-size: 14px;
  font-weight: 600;
  transition: transform .16s ease, box-shadow .2s ease, filter .2s ease, opacity .2s ease, background-color .2s ease;
}

.primaryButton {
  color: var(--color-primary-light-1000);
  background: linear-gradient(135deg, var(--color-primary), var(--color-primary-dark-100));
  box-shadow: 0 8px 18px -6px var(--color-primary-alpha-500);

  &:hover:not(:disabled) {
    transform: translateY(-1px);
    filter: brightness(1.04);
    box-shadow: 0 10px 22px -6px var(--color-primary-alpha-400);
  }

  &:active:not(:disabled) {
    transform: scale(0.99);
  }
}

.submitButton {
  min-height: 44px;
  margin-top: 6px;
}

.secondaryButton {
  color: var(--color-font);
  background: var(--color-primary-alpha-900);
  font-weight: 500;

  &:hover:not(:disabled) {
    background: var(--color-primary-alpha-800);
  }
}

.primaryButton:disabled, .secondaryButton:disabled {
  opacity: .45;
  cursor: default;
  transform: none;
  box-shadow: none;
}

.error {
  display: flex;
  align-items: center;
  gap: 8px;
  margin: 2px 0 0;
  padding: 9px 12px;
  border-radius: 10px;
  color: var(--color-error, #d64545);
  background: rgba(214, 69, 69, .1);
  font-size: 12.5px;
  line-height: 1.45;
}

.errorIcon {
  flex: none;
}

.loadingState {
  margin: 0;
  color: var(--color-font-label);
  text-align: center;
}

.pageHeader {
  justify-content: space-between;
  align-items: flex-start;
}

.avatar {
  display: flex;
  align-items: center;
  justify-content: center;
  width: 48px;
  height: 48px;
  border-radius: 50%;
  color: var(--color-primary-light-1000);
  background: linear-gradient(135deg, var(--color-primary), var(--color-primary-dark-100));
  font-size: 20px;
  font-weight: 600;
}

.summary {
  display: grid;
  gap: 5px;
  margin: 24px 0 18px;
  padding-bottom: 18px;
  border-bottom: 1px solid var(--color-primary-alpha-800);
}

.summary strong { font-size: 18px; }
.summary span { color: var(--color-font-label); font-size: 13px; }

.details {
  display: grid;
  gap: 1px;
  margin: 0;
  overflow: hidden;
  border-radius: @auth-radius;
  background: var(--color-primary-alpha-800);
}

.details div {
  display: flex;
  justify-content: space-between;
  gap: 20px;
  padding: 13px 15px;
  background: var(--color-content-background);
}

.details dt { color: var(--color-font-label); }
.details dd { margin: 0; text-align: right; word-break: break-all; }
.success { color: var(--color-primary); }
.warning { color: var(--color-error, #d64545); }

.syncSection {
  margin-top: 20px;
  padding-top: 18px;
  border-top: 1px solid var(--color-primary-alpha-800);
}

.compactPage {
  flex-direction: column;
  align-items: stretch;
  justify-content: flex-start;
  padding: 0;
  background: var(--color-content-background);

  .panel {
    flex: 1;
    width: 100%;
    min-height: 0;
    overflow-y: auto;
    border: 0;
    border-radius: 0;
    box-shadow: none;
  }

  .authPanel {
    padding: 8px 34px 26px;
  }
}

.windowBar {
  position: relative;
  z-index: 2;
  display: flex;
  align-items: center;
  flex: none;
  height: 44px;
  padding: 8px 10px 0;
  box-sizing: border-box;
  background: var(--color-content-background);
}

.windowDrag {
  flex: 1;
  height: 100%;
  -webkit-app-region: drag;
}

.windowButton {
  flex: none;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 30px;
  height: 30px;
  margin-left: 4px;
  border: 0;
  border-radius: 50%;
  color: var(--color-font-label);
  background: transparent;
  cursor: pointer;
  -webkit-app-region: no-drag;
  transition: background-color .16s ease, color .16s ease;

  &:hover {
    color: var(--color-font);
    background: var(--color-primary-alpha-900);
  }
}

.windowCloseButton:hover {
  color: #e5484d;
  background: rgba(229, 72, 77, .14);
}

.syncSection h2 {
  margin: 0;
  font-size: 16px;
  font-weight: 600;
}

.syncStatus {
  margin: 7px 0 0;
  color: var(--color-font);
  font-size: 13px;
  line-height: 1.5;
}

.syncMeta {
  margin: 4px 0 0;
  color: var(--color-font-label);
  font-size: 12px;
  line-height: 1.5;
  overflow-wrap: anywhere;
}

.syncActions {
  display: flex;
  gap: 10px;
  margin-top: 12px;
}

.actions {
  display: flex;
  gap: 10px;
  margin-top: 22px;
}

@media (max-height: 700px) {
  .page {
    align-items: flex-start;
    padding-top: 20px;
  }

  .compactPage {
    align-items: stretch;
    padding-top: 0;
  }
}
</style>
