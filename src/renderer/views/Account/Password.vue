<template>
  <main :class="$style.page">
    <section :class="$style.panel">
      <button type="button" :class="$style.back" @click="goBack">‹ {{ $t('account__back') }}</button>
      <p :class="$style.eyebrow">{{ $t('account__center_label') }}</p>
      <h1>{{ $t('account__change_password_title') }}</h1>
      <p :class="$style.caption">{{ $t('account__change_password_caption') }}</p>

      <form :class="$style.form" @submit.prevent="handleSubmit">
        <label :class="$style.field">
          <span :class="$style.fieldLabel">{{ $t('account__old_password') }}</span>
          <div :class="$style.inputShell">
            <input v-model="form.oldPassword" :type="showOldPassword ? 'text' : 'password'" autocomplete="current-password" required>
            <button
              type="button"
              :class="$style.eyeButton"
              :aria-label="showOldPassword ? $t('account__hide_password') : $t('account__show_password')"
              :aria-pressed="showOldPassword"
              :title="showOldPassword ? $t('account__hide_password') : $t('account__show_password')"
              @click="showOldPassword = !showOldPassword"
            >
              <svg v-if="showOldPassword" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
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

        <label :class="$style.field">
          <span :class="$style.fieldLabel">{{ $t('account__new_password') }}</span>
          <div :class="$style.inputShell">
            <input v-model="form.newPassword" :type="showNewPassword ? 'text' : 'password'" autocomplete="new-password" required>
            <button
              type="button"
              :class="$style.eyeButton"
              :aria-label="showNewPassword ? $t('account__hide_password') : $t('account__show_password')"
              :aria-pressed="showNewPassword"
              :title="showNewPassword ? $t('account__hide_password') : $t('account__show_password')"
              @click="showNewPassword = !showNewPassword"
            >
              <svg v-if="showNewPassword" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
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

        <label :class="$style.field">
          <span :class="$style.fieldLabel">{{ $t('account__password_confirm') }}</span>
          <div :class="$style.inputShell">
            <input v-model="form.confirmPassword" :type="showConfirmPassword ? 'text' : 'password'" autocomplete="new-password" required>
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

        <p v-if="errorMessage" :class="$style.error" role="alert">{{ errorMessage }}</p>
        <div :class="$style.actions">
          <button type="button" :class="$style.secondaryButton" @click="goBack">{{ $t('account__cancel') }}</button>
          <button type="submit" :class="$style.primaryButton" :disabled="submitting">
            {{ submitting ? $t('account__loading') : $t('account__save_password') }}
          </button>
        </div>
      </form>
    </section>
  </main>
</template>

<script setup lang="ts">
import { reactive, ref } from '@common/utils/vueTools'
import { useRouter } from '@common/utils/vueRouter'
import { useI18n } from '@renderer/plugins/i18n'
import { AuthApiError } from '@renderer/features/auth/api'
import { authUser, changePassword } from '@renderer/features/auth/state'

const router = useRouter()
const t = useI18n()
const submitting = ref(false)
const errorMessage = ref('')
const showOldPassword = ref(false)
const showNewPassword = ref(false)
const showConfirmPassword = ref(false)
const form = reactive({ oldPassword: '', newPassword: '', confirmPassword: '' })

const goBack = () => {
  void router.push('/account')
}

const handleSubmit = async() => {
  errorMessage.value = ''
  if (!authUser.value) {
    goBack()
    return
  }
  if (form.newPassword !== form.confirmPassword) {
    errorMessage.value = t('account__password_mismatch')
    return
  }
  submitting.value = true
  try {
    await changePassword(form.oldPassword, form.newPassword)
    goBack()
  } catch (error) {
    errorMessage.value = error instanceof AuthApiError ? error.message : t('account__unknown_error')
  } finally {
    submitting.value = false
  }
}
</script>

<style lang="less" module>
@import '@renderer/assets/styles/layout.less';

@auth-radius: 12px;

.page {
  height: 100%;
  overflow: auto;
  display: flex;
  justify-content: center;
  padding: 44px 24px;
  box-sizing: border-box;
}

.panel {
  width: min(100%, 560px);
  align-self: flex-start;
  padding: 28px 32px 32px;
  border-radius: 16px;
  border: 1px solid var(--color-primary-alpha-800);
  background: var(--color-content-background);
  box-shadow: 0 14px 36px rgba(0, 0, 0, .1);
  box-sizing: border-box;
}

.back {
  display: block;
  border: 0;
  margin: 0 0 24px;
  padding: 0;
  color: var(--color-primary);
  background: none;
  cursor: pointer;
  font-size: 13px;
}

.eyebrow {
  margin: 0 0 4px;
  color: var(--color-primary);
  font-size: 12px;
  letter-spacing: .04em;
}

h1 { margin: 0; font-size: 22px; font-weight: 600; }
.caption { margin: 8px 0 24px; color: var(--color-font-label); font-size: 13px; }

.form { display: grid; gap: 15px; }
.field { display: grid; gap: 6px; }
.fieldLabel { color: var(--color-font-label); font-size: 12px; font-weight: 500; padding-left: 3px; }

.inputShell {
  display: flex;
  align-items: center;
  gap: 8px;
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

.error {
  margin: 0;
  padding: 9px 12px;
  border-radius: 10px;
  color: var(--color-error, #d64545);
  background: rgba(214, 69, 69, .1);
  font-size: 12.5px;
  line-height: 1.45;
}

.actions { display: flex; justify-content: flex-end; gap: 10px; margin-top: 8px; }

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
  }
}

.secondaryButton {
  color: var(--color-font);
  background: var(--color-primary-alpha-900);
  font-weight: 500;

  &:hover:not(:disabled) {
    background: var(--color-primary-alpha-800);
  }
}

.primaryButton:disabled { opacity: .45; cursor: default; transform: none; box-shadow: none; }
</style>
