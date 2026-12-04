import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import {
  CheckCircle2,
  Crown,
  Eye,
  EyeOff,
  KeyRound,
  Loader2,
  LogOut,
  Mail,
  QrCode,
  RefreshCw,
  X
} from 'lucide-react'
import { ARKO_CLOUD_PROVIDER_ID } from '@shared/constants'
import { tr } from '@shared/i18n'
import type {
  AppLanguage,
  AppSettings,
  ArkoAccountState,
  ArkoAuthServerCapabilities,
  ArkoCaptchaChallenge,
  ArkoTopUpCheckoutResult,
  ArkoTopUpQuoteResult
} from '@shared/types'

interface Props {
  isDark: boolean
  lang: AppLanguage
  settings: AppSettings
  accountState?: ArkoAccountState
  onUpdateSettings: (partial: Partial<AppSettings>) => Promise<AppSettings>
  onJumpToModels: () => void
}

type AuthTabMode = 'login' | 'register' | 'reset'
type TopUpMode = 'qrcode' | 'redeem'

const QR_POLL_INTERVAL_MS = 2000
const QR_POLL_MAX_ATTEMPTS = 90

function suggestHandleFromEmail(email: string): string {
  const trimmed = email.trim().toLowerCase()
  if (!trimmed) return ''
  if (trimmed.length <= 20) return trimmed
  const [local = ''] = trimmed.split('@')
  return local.replace(/[^a-z0-9._-]/gi, '').slice(0, 20)
}

function formatPaymentMethodLabel(type: string, fallbackName: string, lang: AppLanguage): string {
  const normalized = type.trim().toLowerCase()
  if (normalized === 'alipay') return tr(lang, 'Alipay', '支付宝')
  if (normalized === 'wxpay') return tr(lang, 'WeChat Pay', '微信支付')
  return fallbackName || type
}

function formatPayMoney(amountText?: string, currency = 'CNY'): string {
  const code = (currency || 'CNY').toUpperCase()
  const symbol = code === 'CNY' ? '¥' : code === 'USD' ? '$' : ''
  return `${symbol}${amountText || '0.00'} ${code}`
}

function formatUnixDate(unixSeconds: number, lang: AppLanguage): string {
  if (!unixSeconds || unixSeconds <= 0) return ''
  try {
    const locale = lang === 'zh-CN' ? 'zh-CN' : 'en-US'
    return new Intl.DateTimeFormat(locale, {
      year: 'numeric',
      month: 'short',
      day: 'numeric'
    }).format(new Date(unixSeconds * 1000))
  } catch {
    return ''
  }
}

function formatPlanDuration(value: number, unit: string, lang: AppLanguage): string {
  const n = Math.max(1, value || 1)
  switch (unit) {
    case 'year':
      return tr(lang, n === 1 ? '1 Year' : `${n} Years`, `${n} 年`)
    case 'day':
      return tr(lang, n === 1 ? '1 Day' : `${n} Days`, `${n} 天`)
    case 'hour':
      return tr(lang, n === 1 ? '1 Hour' : `${n} Hours`, `${n} 小时`)
    default:
      return tr(lang, n === 1 ? '1 Month' : `${n} Months`, `${n} 个月`)
  }
}

export const AccountSettingsPanel: React.FC<Props> = ({
  isDark,
  lang,
  settings,
  accountState,
  onUpdateSettings,
  onJumpToModels
}) => {
  const [mode, setMode] = useState<AuthTabMode>('login')

  const [capabilities, setCapabilities] = useState<ArkoAuthServerCapabilities>(
    accountState?.capabilities || {
      registerEnabled: true,
      passwordLoginEnabled: true,
      passwordRegisterEnabled: true,
      emailVerificationRequired: false,
      registerCaptchaEnabled: true
    }
  )
  const [captcha, setCaptcha] = useState<ArkoCaptchaChallenge | null>(null)
  const [loadingCaptcha, setLoadingCaptcha] = useState(false)

  const [loginIdentifier, setLoginIdentifier] = useState('')
  const [loginPassword, setLoginPassword] = useState('')
  const [showPassword, setShowPassword] = useState(false)

  const [twoFactorToken, setTwoFactorToken] = useState<string | null>(null)
  const [twoFactorCode, setTwoFactorCode] = useState('')

  const [regStep, setRegStep] = useState<1 | 2>(1)
  const [regEmail, setRegEmail] = useState('')
  const [regUsername, setRegUsername] = useState('')
  const [regUsernameTouched, setRegUsernameTouched] = useState(false)
  const [regPassword, setRegPassword] = useState('')
  const [regConfirmPassword, setRegConfirmPassword] = useState('')
  const [regEmailCode, setRegEmailCode] = useState('')
  const [regCaptchaCode, setRegCaptchaCode] = useState('')
  const [emailCodeCountdown, setEmailCodeCountdown] = useState(0)
  const [sendingEmailCode, setSendingEmailCode] = useState(false)
  const [showResendCaptcha, setShowResendCaptcha] = useState(false)

  const [resetEmail, setResetEmail] = useState('')

  const [submitting, setSubmitting] = useState(false)
  const [syncingProfile, setSyncingProfile] = useState(false)
  const [topUpMode, setTopUpMode] = useState<TopUpMode>('qrcode')
  const [selectedAmount, setSelectedAmount] = useState<number>(10)
  const [customAmountInput, setCustomAmountInput] = useState<string>('')
  const [selectedPayMethod, setSelectedPayMethod] = useState<string>('alipay')
  const [quoteState, setQuoteState] = useState<ArkoTopUpQuoteResult | null>(null)
  const [quotingAmount, setQuotingAmount] = useState(false)
  const [creatingQrOrder, setCreatingQrOrder] = useState(false)
  const [activeQrOrder, setActiveQrOrder] = useState<ArkoTopUpCheckoutResult | null>(null)
  const [qrOrderStatus, setQrOrderStatus] = useState<string>('pending')
  const [checkingOrderNow, setCheckingOrderNow] = useState(false)
  const [redeemCodeInput, setRedeemCodeInput] = useState('')
  const [redeeming, setRedeeming] = useState(false)
  const [purchasingPlanId, setPurchasingPlanId] = useState<number | null>(null)

  const [feedback, setFeedback] = useState<{ kind: 'ok' | 'err'; text: string } | null>(null)
  const creditedTradeNoRef = useRef<string>('')

  const billing = accountState?.billing || null
  const supportsQrTopUp = Boolean(billing?.topup?.supportsQrcodeCheckout)
  const enableRedemption = billing?.topup ? billing.topup.enableRedemption : true
  const payMethods = useMemo(() => billing?.topup?.payMethods || [], [billing?.topup?.payMethods])
  const amountPresets = useMemo(() => {
    const raw = billing?.topup?.amountOptions
    return raw && raw.length > 0 ? raw : [5, 10, 20, 50, 100]
  }, [billing?.topup?.amountOptions])

  useEffect(() => {
    if (!supportsQrTopUp && enableRedemption) {
      setTopUpMode('redeem')
    } else if (supportsQrTopUp) {
      setTopUpMode('qrcode')
    }
  }, [supportsQrTopUp, enableRedemption])

  useEffect(() => {
    if (payMethods.length > 0 && !payMethods.some((m) => m.type === selectedPayMethod)) {
      setSelectedPayMethod(payMethods[0].type)
    }
  }, [payMethods, selectedPayMethod])

  useEffect(() => {
    if (amountPresets.length > 0 && !customAmountInput.trim()) {
      if (!amountPresets.includes(selectedAmount)) {
        setSelectedAmount(amountPresets[0])
      }
    }
  }, [amountPresets, customAmountInput, selectedAmount])

  const loadCaptcha = useCallback(async () => {
    setLoadingCaptcha(true)
    setRegCaptchaCode('')
    try {
      const ch = await window.arko.getRegisterCaptcha()
      setCaptcha(ch)
    } finally {
      setLoadingCaptcha(false)
    }
  }, [])

  useEffect(() => {
    let active = true
    void window.arko.getAuthCapabilities().then((caps) => {
      if (!active) return
      setCapabilities(caps)
    })
    return () => {
      active = false
    }
  }, [])

  useEffect(() => {
    if (accountState?.authenticated && !accountState.billing) {
      void window.arko.refreshAccountProfile()
    }
  }, [accountState?.authenticated, accountState?.billing])

  useEffect(() => {
    if (mode === 'register' && capabilities.registerCaptchaEnabled && !accountState?.authenticated) {
      void loadCaptcha()
    }
  }, [mode, capabilities.registerCaptchaEnabled, accountState?.authenticated, loadCaptcha])

  useEffect(() => {
    if (emailCodeCountdown <= 0) return
    const timer = window.setTimeout(() => setEmailCodeCountdown((s) => Math.max(0, s - 1)), 1000)
    return () => window.clearTimeout(timer)
  }, [emailCodeCountdown])

  const effectiveTopUpAmount = useMemo(() => {
    const trimmed = customAmountInput.trim()
    if (trimmed) {
      const parsed = Math.floor(Number(trimmed))
      return Number.isFinite(parsed) && parsed > 0 ? parsed : 0
    }
    return selectedAmount
  }, [customAmountInput, selectedAmount])

  useEffect(() => {
    if (!accountState?.authenticated || !supportsQrTopUp || topUpMode !== 'qrcode') {
      return
    }
    if (effectiveTopUpAmount <= 0) {
      setQuoteState(null)
      return
    }
    let cancelled = false
    setQuotingAmount(true)
    const timer = window.setTimeout(() => {
      void window.arko.quoteTopUpAmount(effectiveTopUpAmount).then((res) => {
        if (cancelled) return
        setQuotingAmount(false)
        setQuoteState(res)
      })
    }, 180)
    return () => {
      cancelled = true
      window.clearTimeout(timer)
    }
  }, [accountState?.authenticated, supportsQrTopUp, topUpMode, effectiveTopUpAmount])

  useEffect(() => {
    const tradeNo = activeQrOrder?.tradeNo
    if (!tradeNo) return

    let cancelled = false
    let attempts = 0
    let timer = 0

    const pollOnce = async (): Promise<void> => {
      attempts += 1
      try {
        const res = await window.arko.checkTopUpOrderStatus(tradeNo)
        if (cancelled) return
        if (res.ok && res.status) {
          setQrOrderStatus(res.status)
          if (res.status === 'success' && creditedTradeNoRef.current !== tradeNo) {
            creditedTradeNoRef.current = tradeNo
            const creditedUsd = activeQrOrder?.creditedUsd
            setActiveQrOrder(null)
            setFeedback({
              kind: 'ok',
              text: tr(
                lang,
                `Payment confirmed${typeof creditedUsd === 'number' ? ` (+$${creditedUsd.toFixed(2)})` : ''}`,
                `支付已到账${typeof creditedUsd === 'number' ? ` (+$${creditedUsd.toFixed(2)})` : ''}`
              )
            })
            return
          }
          if (res.status === 'manual_review' || res.status === 'expired') {
            return
          }
        }
      } catch {
        // ignore
      }
      if (!cancelled && attempts < QR_POLL_MAX_ATTEMPTS) {
        timer = window.setTimeout(() => {
          void pollOnce()
        }, QR_POLL_INTERVAL_MS)
      }
    }

    void pollOnce()
    return () => {
      cancelled = true
      window.clearTimeout(timer)
    }
  }, [activeQrOrder, lang])

  const handleEmailChange = (val: string): void => {
    setRegEmail(val)
    if (!regUsernameTouched) {
      setRegUsername(suggestHandleFromEmail(val))
    }
  }

  const handleSendEmailCode = async (e?: React.FormEvent): Promise<void> => {
    e?.preventDefault()
    setFeedback(null)

    const cleanEmail = regEmail.trim().toLowerCase()
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(cleanEmail)) {
      setFeedback({
        kind: 'err',
        text: tr(lang, 'Enter a valid email address.', '请输入有效的邮箱地址')
      })
      return
    }

    const needCaptcha = capabilities.registerCaptchaEnabled && captcha?.enabled !== false
    if (needCaptcha && (!captcha?.captchaId || !regCaptchaCode.trim())) {
      if (!captcha?.captchaId) void loadCaptcha()
      setFeedback({
        kind: 'err',
        text: tr(lang, 'Enter the image code.', '请输入图形验证码')
      })
      return
    }

    setSendingEmailCode(true)
    const res = await window.arko.sendEmailVerificationCode({
      email: cleanEmail,
      captchaId: needCaptcha ? captcha?.captchaId : undefined,
      captchaCode: needCaptcha ? regCaptchaCode.trim() : undefined
    })
    setSendingEmailCode(false)

    if (res.ok) {
      setEmailCodeCountdown(60)
      setShowResendCaptcha(false)
      setRegStep(2)
      if (capabilities.registerCaptchaEnabled) void loadCaptcha()
      setFeedback({
        kind: 'ok',
        text: tr(lang, `Code sent to ${cleanEmail}`, `验证码已发送至 ${cleanEmail}`)
      })
    } else {
      if (capabilities.registerCaptchaEnabled) void loadCaptcha()
      setFeedback({
        kind: 'err',
        text: res.error || tr(lang, 'Failed to send code', '验证码发送失败')
      })
    }
  }

  const handleLoginSubmit = async (e: React.FormEvent): Promise<void> => {
    e.preventDefault()
    setFeedback(null)

    if (twoFactorToken) {
      if (!twoFactorCode.trim()) {
        setFeedback({
          kind: 'err',
          text: tr(lang, 'Enter your 2FA code.', '请输入两步验证码')
        })
        return
      }
      setSubmitting(true)
      const res = await window.arko.verifyTwoFactorLogin({
        flowToken: twoFactorToken,
        code: twoFactorCode.trim()
      })
      setSubmitting(false)
      if (res.ok) {
        setTwoFactorToken(null)
        setTwoFactorCode('')
        setLoginPassword('')
      } else {
        setFeedback({
          kind: 'err',
          text: res.error || tr(lang, 'Verification failed', '验证失败')
        })
      }
      return
    }

    if (!loginIdentifier.trim() || !loginPassword) {
      setFeedback({
        kind: 'err',
        text: tr(lang, 'Enter email and password.', '请输入邮箱与密码')
      })
      return
    }

    setSubmitting(true)
    const res = await window.arko.loginAccount({
      identifier: loginIdentifier.trim(),
      password: loginPassword
    })
    setSubmitting(false)

    if (res.requiresTwoFactor && res.twoFactorFlowToken) {
      setTwoFactorToken(res.twoFactorFlowToken)
      setTwoFactorCode('')
      return
    }

    if (res.ok) {
      setLoginPassword('')
    } else {
      const lockSuffix = res.lockoutMinutes
        ? tr(lang, ` (Locked ~${res.lockoutMinutes}m)`, `（约 ${res.lockoutMinutes} 分钟后再试）`)
        : ''
      setFeedback({
        kind: 'err',
        text: `${res.error || tr(lang, 'Sign in failed', '登录失败')}${lockSuffix}`
      })
    }
  }

  const handleRegisterSubmit = async (e: React.FormEvent): Promise<void> => {
    e.preventDefault()
    setFeedback(null)

    const cleanEmail = regEmail.trim().toLowerCase()
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(cleanEmail)) {
      setRegStep(1)
      setFeedback({ kind: 'err', text: tr(lang, 'Invalid email.', '邮箱格式有误') })
      return
    }
    if (!regEmailCode.trim()) {
      setFeedback({ kind: 'err', text: tr(lang, 'Enter email code.', '请输入邮件验证码') })
      return
    }
    if ([...regPassword].length < 8) {
      setFeedback({ kind: 'err', text: tr(lang, 'Password needs 8+ chars.', '密码至少 8 位') })
      return
    }
    if (regPassword !== regConfirmPassword) {
      setFeedback({ kind: 'err', text: tr(lang, 'Passwords do not match.', '两次密码不一致') })
      return
    }

    setSubmitting(true)
    const res = await window.arko.registerAccount({
      email: cleanEmail,
      username: cleanEmail.length > 20 ? regUsername.trim() || undefined : undefined,
      password: regPassword,
      verificationCode: regEmailCode.trim()
    })
    setSubmitting(false)

    if (res.ok) {
      setRegPassword('')
      setRegConfirmPassword('')
      setRegEmailCode('')
      setRegCaptchaCode('')
      setShowResendCaptcha(false)
      setRegStep(1)
    } else {
      setFeedback({
        kind: 'err',
        text: res.error || tr(lang, 'Registration failed', '注册失败')
      })
    }
  }

  const handleResetSubmit = async (e: React.FormEvent): Promise<void> => {
    e.preventDefault()
    setFeedback(null)
    if (!resetEmail.trim()) {
      setFeedback({ kind: 'err', text: tr(lang, 'Enter your email.', '请输入注册邮箱') })
      return
    }
    setSubmitting(true)
    const res = await window.arko.sendPasswordResetEmail(resetEmail.trim())
    setSubmitting(false)
    if (res.ok) {
      setFeedback({
        kind: 'ok',
        text: tr(lang, 'Reset link sent if account exists.', '重置链接已发送，请查收邮箱')
      })
    } else {
      setFeedback({
        kind: 'err',
        text: res.error || tr(lang, 'Failed to send reset email', '发送失败')
      })
    }
  }

  const handleRefreshAccount = async (): Promise<void> => {
    setSyncingProfile(true)
    setFeedback(null)
    const res = await window.arko.refreshAccountProfile()
    setSyncingProfile(false)
    if (!res.ok && res.error) {
      setFeedback({ kind: 'err', text: res.error })
    }
  }

  const handleCreateQrOrder = async (): Promise<void> => {
    setFeedback(null)
    if (effectiveTopUpAmount <= 0) {
      setFeedback({ kind: 'err', text: tr(lang, 'Enter a valid amount.', '请输入有效金额') })
      return
    }
    const minTopup = billing?.topup?.minTopup || 1
    if (effectiveTopUpAmount < minTopup) {
      setFeedback({
        kind: 'err',
        text: tr(lang, `Minimum is $${minTopup}.`, `最低充值 $${minTopup}`)
      })
      return
    }

    setCreatingQrOrder(true)
    let confirmedPayAmount =
      quoteState?.ok && quoteState.amount === effectiveTopUpAmount
        ? quoteState.payAmount || ''
        : ''
    if (!confirmedPayAmount) {
      const freshQuote = await window.arko.quoteTopUpAmount(effectiveTopUpAmount)
      setQuoteState(freshQuote)
      if (!freshQuote.ok || !freshQuote.payAmount) {
        setCreatingQrOrder(false)
        setFeedback({
          kind: 'err',
          text: freshQuote.error || tr(lang, 'Quote unavailable.', '无法获取报价')
        })
        return
      }
      confirmedPayAmount = freshQuote.payAmount
    }

    const orderRes = await window.arko.createTopUpQrOrder({
      amount: effectiveTopUpAmount,
      paymentMethod: selectedPayMethod,
      confirmedPayAmount
    })
    setCreatingQrOrder(false)

    if (orderRes.priceChanged && orderRes.latestPayAmount) {
      setQuoteState({
        ok: true,
        amount: effectiveTopUpAmount,
        payAmount: orderRes.latestPayAmount,
        payCurrency: billing?.topup?.payCurrency || 'CNY',
        creditedUsd: effectiveTopUpAmount
      })
      setFeedback({
        kind: 'err',
        text: tr(
          lang,
          `Price updated to ${orderRes.latestPayAmount}. Click again to confirm.`,
          `实付已更新为 ${orderRes.latestPayAmount}，请再次点击确认`
        )
      })
      return
    }

    if (!orderRes.ok || !orderRes.tradeNo) {
      setFeedback({
        kind: 'err',
        text: orderRes.error || tr(lang, 'Failed to create QR order.', '创建订单失败')
      })
      return
    }

    setQrOrderStatus('pending')
    setActiveQrOrder(orderRes)
  }

  const handleManualCheckOrder = async (): Promise<void> => {
    if (!activeQrOrder?.tradeNo) return
    setCheckingOrderNow(true)
    const res = await window.arko.checkTopUpOrderStatus(activeQrOrder.tradeNo)
    setCheckingOrderNow(false)
    if (res.ok && res.status === 'success') {
      const creditedUsd = activeQrOrder.creditedUsd
      creditedTradeNoRef.current = activeQrOrder.tradeNo
      setActiveQrOrder(null)
      setFeedback({
        kind: 'ok',
        text: tr(
          lang,
          `Payment confirmed${typeof creditedUsd === 'number' ? ` (+$${creditedUsd.toFixed(2)})` : ''}`,
          `支付已到账${typeof creditedUsd === 'number' ? ` (+$${creditedUsd.toFixed(2)})` : ''}`
        )
      })
    } else if (res.status === 'manual_review') {
      setQrOrderStatus('manual_review')
      setFeedback({ kind: 'err', text: tr(lang, 'Pending manual review.', '订单人工审核中') })
    } else {
      setFeedback({ kind: 'ok', text: tr(lang, 'Waiting for payment…', '暂未收到回执，请稍候…') })
    }
  }

  const handleRedeem = async (e: React.FormEvent): Promise<void> => {
    e.preventDefault()
    if (!redeemCodeInput.trim()) return
    setRedeeming(true)
    setFeedback(null)
    const res = await window.arko.redeemAccountCode(redeemCodeInput.trim())
    setRedeeming(false)
    if (res.ok) {
      setRedeemCodeInput('')
      const amt = typeof res.addedUsd === 'number' ? ` (+$${res.addedUsd.toFixed(2)})` : ''
      setFeedback({ kind: 'ok', text: tr(lang, `✓ Redeemed${amt}`, `✓ 兑换成功${amt}`) })
    } else {
      setFeedback({ kind: 'err', text: res.error || tr(lang, 'Invalid code.', '兑换码无效') })
    }
  }

  const handlePurchasePlanWithBalance = async (
    planId: number,
    planTitle: string
  ): Promise<void> => {
    setPurchasingPlanId(planId)
    setFeedback(null)
    const res = await window.arko.purchaseSubscriptionWithBalance(planId)
    setPurchasingPlanId(null)
    if (res.ok) {
      setFeedback({
        kind: 'ok',
        text: tr(lang, `✓ Activated ${planTitle}`, `✓ 已开通「${planTitle}」`)
      })
    } else {
      setFeedback({
        kind: 'err',
        text: res.error || tr(lang, 'Failed to activate plan.', '开通失败，请检查余额')
      })
    }
  }

  const handleLogout = async (): Promise<void> => {
    setSubmitting(true)
    setActiveQrOrder(null)
    await window.arko.logoutAccount()
    setSubmitting(false)
    setFeedback(null)
  }

  const inputCls = `w-full h-9 px-3 rounded-xl border text-[12.5px] outline-none transition ${
    isDark
      ? 'bg-[#16161C] border-white/10 focus:border-indigo-400 text-zinc-100 placeholder:text-zinc-500'
      : 'bg-zinc-50 border-black/10 focus:border-indigo-500 text-zinc-900 placeholder:text-zinc-400'
  }`

  const groupCardCls = `rounded-2xl border divide-y overflow-hidden ${
    isDark
      ? 'bg-white/[0.025] border-white/[0.07] divide-white/[0.06]'
      : 'bg-white border-black/[0.07] divide-black/[0.06]'
  }`

  const user = accountState?.user
  const isCloudActive = settings.activeProviderId === ARKO_CLOUD_PROVIDER_ID

  /* ==================== AUTHENTICATED VIEW ==================== */
  if (accountState?.authenticated && user) {
    const effectiveRemaining =
      typeof billing?.effectiveRemainingUsd === 'number'
        ? billing.effectiveRemainingUsd
        : typeof user.remainingUsd === 'number'
          ? user.remainingUsd
          : 0
    const walletRemaining =
      typeof billing?.walletRemainingUsd === 'number'
        ? billing.walletRemainingUsd
        : typeof user.walletRemainingUsd === 'number'
          ? user.walletRemainingUsd
          : effectiveRemaining
    const subRemaining =
      typeof billing?.subscription?.remainingUsd === 'number'
        ? billing.subscription.remainingUsd
        : 0
    const hasActiveSub = Boolean(billing?.subscription?.hasActive)
    const effectiveUnlimited = Boolean(billing?.effectiveUnlimited || user.effectiveUnlimited)
    const used = typeof user.usedUsd === 'number' ? user.usedUsd : 0
    const avatarChar = (user.email || user.displayName || user.username || 'A')
      .trim()
      .charAt(0)
      .toUpperCase()
    const plans = accountState.plans || []

    return (
      <div className="flex-1 overflow-y-auto px-6 py-5 space-y-5 text-[13px]">
        {/* Unified Profile + Balance Card */}
        <div className={groupCardCls}>
          <div className="p-4 flex items-center justify-between gap-3">
            <div className="flex items-center gap-3 min-w-0">
              <div className="w-9 h-9 rounded-full bg-indigo-600 text-white font-semibold text-sm flex items-center justify-center shrink-0">
                {avatarChar}
              </div>
              <div className="min-w-0">
                <div className="font-medium truncate">
                  {user.email || user.displayName || user.username}
                </div>
                <div className="text-[11.5px] opacity-50 truncate">
                  {isCloudActive ? (
                    <button
                      type="button"
                      onClick={onJumpToModels}
                      className="text-emerald-500 hover:underline cursor-pointer"
                    >
                      Arko Cloud · {settings.activeModelId}
                    </button>
                  ) : (
                    <button
                      type="button"
                      onClick={() => {
                        const cloudProv = settings.providers.find(
                          (p) => p.id === ARKO_CLOUD_PROVIDER_ID || p.isArkoCloud
                        )
                        void onUpdateSettings({
                          activeProviderId: ARKO_CLOUD_PROVIDER_ID,
                          activeModelId: cloudProv?.defaultModelId || 'gemini-4-carbon'
                        })
                      }}
                      className="text-indigo-500 hover:underline cursor-pointer"
                    >
                      {tr(lang, 'Use Arko Cloud →', '切换为默认引擎 →')}
                    </button>
                  )}
                </div>
              </div>
            </div>

            <div className="flex items-center gap-1.5 shrink-0">
              <button
                type="button"
                disabled={syncingProfile}
                onClick={() => void handleRefreshAccount()}
                title={tr(lang, 'Sync', '同步')}
                className={`h-7.5 px-2.5 rounded-lg border text-xs inline-flex items-center gap-1 transition cursor-pointer ${
                  isDark
                    ? 'border-white/10 hover:bg-white/8'
                    : 'border-black/10 hover:bg-zinc-100'
                }`}
              >
                <RefreshCw size={11.5} className={syncingProfile ? 'animate-spin' : ''} />
                <span>{tr(lang, 'Sync', '同步')}</span>
              </button>
              <button
                type="button"
                disabled={submitting}
                onClick={() => void handleLogout()}
                className={`h-7.5 px-2.5 rounded-lg border text-xs inline-flex items-center gap-1 text-rose-500 transition cursor-pointer ${
                  isDark
                    ? 'border-rose-500/25 hover:bg-rose-500/12'
                    : 'border-rose-200 hover:bg-rose-50'
                }`}
              >
                <LogOut size={11.5} />
                <span>{tr(lang, 'Sign Out', '退出')}</span>
              </button>
            </div>
          </div>

          <div className="px-4 py-3 flex items-center justify-between gap-4">
            <div>
              <div className="text-[11.5px] opacity-50">{tr(lang, 'Available Balance', '可用余额')}</div>
              <div className="text-lg font-semibold text-emerald-500 tabular-nums">
                {effectiveUnlimited ? tr(lang, 'Unlimited', '不限额') : `$${effectiveRemaining.toFixed(2)}`}
              </div>
              {hasActiveSub && (
                <div className="text-[11px] opacity-45">
                  {tr(
                    lang,
                    `Wallet $${walletRemaining.toFixed(2)} · Plan $${subRemaining.toFixed(2)}`,
                    `钱包 $${walletRemaining.toFixed(2)} · 套餐 $${subRemaining.toFixed(2)}`
                  )}
                </div>
              )}
            </div>

            <div className="text-right text-xs opacity-55">
              <div>
                {tr(lang, 'Used', '已用')} ${used.toFixed(2)}
              </div>
              <div className="text-[11px] opacity-75">
                {user.requestCount ?? 0} {tr(lang, 'requests', '次请求')}
              </div>
            </div>
          </div>

          {hasActiveSub &&
            billing?.subscription?.items &&
            billing.subscription.items.map((item) => {
              const expireText = formatUnixDate(item.endTime, lang)
              return (
                <div
                  key={item.id}
                  className="px-4 py-2.5 flex items-center justify-between gap-2 text-xs"
                >
                  <div className="flex items-center gap-2 min-w-0">
                    <Crown size={13} className="text-amber-500 shrink-0" />
                    <span className="font-medium truncate">{item.planTitle}</span>
                    <span className="opacity-55">
                      {item.unlimited ? tr(lang, 'Unlimited', '不限额') : `$${item.remainingUsd.toFixed(2)}`}
                    </span>
                  </div>
                  {expireText && <span className="opacity-45 shrink-0">{expireText}</span>}
                </div>
              )
            })}
        </div>

        {/* Top Up / Redeem */}
        {(supportsQrTopUp || enableRedemption) && (
          <div className="space-y-1.5">
            <div className="px-1 flex items-center justify-between">
              <span className="text-[11.5px] font-medium opacity-45">
                {tr(lang, 'Add Credits', '额度充值')}
              </span>

              {supportsQrTopUp && enableRedemption && (
                <div
                  className={`inline-flex p-0.5 rounded-lg border text-[11px] ${
                    isDark ? 'bg-[#15151A] border-white/8' : 'bg-zinc-100 border-black/6'
                  }`}
                >
                  <button
                    type="button"
                    onClick={() => {
                      setTopUpMode('qrcode')
                      setFeedback(null)
                    }}
                    className={`h-6 px-2.5 rounded-md font-medium transition cursor-pointer ${
                      topUpMode === 'qrcode'
                        ? isDark
                          ? 'bg-white/[0.12] text-white'
                          : 'bg-white text-zinc-900 shadow-2xs'
                        : 'opacity-55 hover:opacity-90'
                    }`}
                  >
                    {tr(lang, 'QR Pay', '扫码充值')}
                  </button>
                  <button
                    type="button"
                    onClick={() => {
                      setTopUpMode('redeem')
                      setActiveQrOrder(null)
                      setFeedback(null)
                    }}
                    className={`h-6 px-2.5 rounded-md font-medium transition cursor-pointer ${
                      topUpMode === 'redeem'
                        ? isDark
                          ? 'bg-white/[0.12] text-white'
                          : 'bg-white text-zinc-900 shadow-2xs'
                        : 'opacity-55 hover:opacity-90'
                    }`}
                  >
                    {tr(lang, 'Redeem', '兑换码')}
                  </button>
                </div>
              )}
            </div>

            <div className={`${groupCardCls} p-4`}>
              {supportsQrTopUp && topUpMode === 'qrcode' ? (
                activeQrOrder ? (
                  <div className="flex flex-col sm:flex-row items-center gap-5">
                    <div className="p-2 rounded-xl bg-white border border-zinc-200 shrink-0">
                      <img
                        src={activeQrOrder.qrImageDataUrl || activeQrOrder.qrImageUrl}
                        alt="QR"
                        className="w-36 h-36 object-contain select-none"
                      />
                    </div>

                    <div className="flex-1 space-y-2.5 text-center sm:text-left">
                      <div className="text-xs opacity-60">
                        {formatPaymentMethodLabel(
                          activeQrOrder.paymentMethod || selectedPayMethod,
                          '',
                          lang
                        )}
                      </div>
                      <div className="text-lg font-bold">
                        {formatPayMoney(activeQrOrder.payAmount, activeQrOrder.payCurrency)}
                      </div>
                      <div className="flex items-center justify-center sm:justify-start gap-1.5 text-xs text-emerald-500">
                        <Loader2 size={12} className="animate-spin shrink-0" />
                        <span>
                          {qrOrderStatus === 'manual_review'
                            ? tr(lang, 'Pending review…', '审核中…')
                            : tr(lang, 'Waiting for payment…', '等待扫码支付…')}
                        </span>
                      </div>

                      <div className="flex items-center justify-center sm:justify-start gap-2 pt-1">
                        <button
                          type="button"
                          disabled={checkingOrderNow}
                          onClick={() => void handleManualCheckOrder()}
                          className="h-8 px-3 rounded-lg bg-indigo-600 text-white text-xs font-medium hover:bg-indigo-500 cursor-pointer"
                        >
                          {tr(lang, "I've Paid", '我已支付')}
                        </button>
                        <button
                          type="button"
                          onClick={() => setActiveQrOrder(null)}
                          className="h-8 px-2.5 rounded-lg border text-xs opacity-70 hover:opacity-100 border-black/10 dark:border-white/10 cursor-pointer"
                        >
                          {tr(lang, 'Cancel', '取消')}
                        </button>
                      </div>
                    </div>
                  </div>
                ) : (
                  <div className="space-y-3">
                    <div className="flex flex-wrap items-center gap-1.5">
                      {amountPresets.map((amt) => {
                        const isSelected = !customAmountInput.trim() && selectedAmount === amt
                        const discount = billing?.topup?.discount?.[String(amt)]
                        const hasDiscount = typeof discount === 'number' && discount > 0 && discount < 1
                        return (
                          <button
                            key={amt}
                            type="button"
                            onClick={() => {
                              setCustomAmountInput('')
                              setSelectedAmount(amt)
                            }}
                            className={`h-8.5 px-3 rounded-xl border text-xs font-semibold inline-flex items-center gap-1 transition cursor-pointer ${
                              isSelected
                                ? 'bg-indigo-600 border-indigo-500 text-white'
                                : isDark
                                  ? 'bg-[#16161C] border-white/10 hover:border-white/25'
                                  : 'bg-zinc-50 border-black/10 hover:border-black/25'
                            }`}
                          >
                            <span>${amt}</span>
                            {hasDiscount && (
                              <span className="text-[10px] opacity-85">
                                {lang === 'zh-CN'
                                  ? `${+(discount * 10).toFixed(1)}折`
                                  : `-${Math.round((1 - discount) * 100)}%`}
                              </span>
                            )}
                          </button>
                        )
                      })}

                      <div className="relative flex items-center w-28">
                        <span className="absolute left-2.5 text-xs opacity-45">$</span>
                        <input
                          type="number"
                          min={billing?.topup?.minTopup || 1}
                          max={billing?.topup?.maxTopup || 10000}
                          step={1}
                          value={customAmountInput}
                          onChange={(e) => setCustomAmountInput(e.target.value)}
                          placeholder={tr(lang, 'Custom', '自定义')}
                          className={`${inputCls} h-8.5 pl-6 pr-2 text-xs`}
                        />
                      </div>
                    </div>

                    <div className="flex flex-wrap items-center justify-between gap-3 pt-0.5">
                      <div className="flex items-center gap-1.5">
                        {payMethods.map((method) => {
                          const active = selectedPayMethod === method.type
                          const isWechat = method.type === 'wxpay'
                          return (
                            <button
                              key={method.type}
                              type="button"
                              onClick={() => setSelectedPayMethod(method.type)}
                              className={`h-8 px-2.5 rounded-lg border text-xs font-medium inline-flex items-center gap-1.5 transition cursor-pointer ${
                                active
                                  ? isWechat
                                    ? 'border-emerald-500/60 bg-emerald-500/12 text-emerald-600 dark:text-emerald-300'
                                    : 'border-sky-500/60 bg-sky-500/12 text-sky-600 dark:text-sky-300'
                                  : isDark
                                    ? 'border-white/10 opacity-70 hover:opacity-100'
                                    : 'border-black/10 opacity-70 hover:opacity-100'
                              }`}
                            >
                              <span
                                className={`w-1.5 h-1.5 rounded-full ${
                                  isWechat ? 'bg-emerald-500' : 'bg-sky-500'
                                }`}
                              />
                              <span>{formatPaymentMethodLabel(method.type, method.name, lang)}</span>
                            </button>
                          )
                        })}
                      </div>

                      <div className="flex items-center gap-3">
                        <span className="text-sm font-semibold tabular-nums">
                          {quotingAmount ? (
                            <Loader2 size={13} className="animate-spin opacity-50" />
                          ) : quoteState?.ok && quoteState.payAmount ? (
                            formatPayMoney(quoteState.payAmount, quoteState.payCurrency)
                          ) : (
                            ''
                          )}
                        </span>

                        <button
                          type="button"
                          disabled={creatingQrOrder || quotingAmount || effectiveTopUpAmount <= 0}
                          onClick={() => void handleCreateQrOrder()}
                          className="h-8 px-3.5 rounded-lg bg-indigo-600 text-white text-xs font-medium hover:bg-indigo-500 disabled:opacity-50 inline-flex items-center gap-1.5 transition cursor-pointer"
                        >
                          {creatingQrOrder ? (
                            <Loader2 size={12} className="animate-spin" />
                          ) : (
                            <QrCode size={12} />
                          )}
                          <span>{tr(lang, 'Pay', '生成付款码')}</span>
                        </button>
                      </div>
                    </div>
                  </div>
                )
              ) : (
                <form onSubmit={(e) => void handleRedeem(e)} className="flex items-center gap-2">
                  <input
                    value={redeemCodeInput}
                    onChange={(e) => setRedeemCodeInput(e.target.value)}
                    placeholder={tr(lang, 'Enter redemption code…', '输入兑换码…')}
                    className={`${inputCls} flex-1 font-mono`}
                  />
                  <button
                    type="submit"
                    disabled={redeeming || !redeemCodeInput.trim()}
                    className="h-9 px-4 rounded-xl bg-indigo-600 text-white text-xs font-medium hover:bg-indigo-500 disabled:opacity-40 shrink-0 cursor-pointer"
                  >
                    {tr(lang, 'Redeem', '兑换')}
                  </button>
                </form>
              )}
            </div>
          </div>
        )}

        {/* Plans */}
        {plans.length > 0 && (
          <div className="space-y-1.5">
            <div className="px-1 text-[11.5px] font-medium opacity-45">
              {tr(lang, 'Plans', '订阅套餐')}
            </div>
            <div className="grid grid-cols-1 sm:grid-cols-2 gap-2.5">
              {plans.map((plan) => {
                const enoughWallet = walletRemaining + 1e-6 >= plan.priceAmount
                const buying = purchasingPlanId === plan.id
                return (
                  <div
                    key={plan.id}
                    className={`p-3.5 rounded-2xl border flex flex-col justify-between gap-2.5 text-xs ${
                      isDark ? 'bg-white/[0.025] border-white/8' : 'bg-white border-black/8'
                    }`}
                  >
                    <div className="space-y-0.5">
                      <div className="flex items-center justify-between gap-2">
                        <span className="font-semibold truncate">{plan.title}</span>
                        <span className="font-bold text-indigo-500">${plan.priceAmount.toFixed(2)}</span>
                      </div>
                      <div className="text-[11px] opacity-55">
                        {formatPlanDuration(plan.durationValue, plan.durationUnit, lang)} ·{' '}
                        {plan.unlimited
                          ? tr(lang, 'Unlimited', '不限额')
                          : `$${plan.totalAmountUsd.toFixed(2)}`}
                      </div>
                    </div>

                    <button
                      type="button"
                      disabled={buying || !enoughWallet}
                      onClick={() => void handlePurchasePlanWithBalance(plan.id, plan.title)}
                      className={`h-7.5 px-3 rounded-lg font-medium inline-flex items-center justify-center gap-1 transition cursor-pointer ${
                        enoughWallet
                          ? 'bg-indigo-600 text-white hover:bg-indigo-500'
                          : 'opacity-40 border border-current/20 cursor-not-allowed'
                      }`}
                    >
                      {buying && <Loader2 size={11.5} className="animate-spin" />}
                      <span>
                        {enoughWallet
                          ? tr(lang, 'Activate', '余额开通')
                          : tr(lang, 'Insufficient Balance', '余额不足')}
                      </span>
                    </button>
                  </div>
                )
              })}
            </div>
          </div>
        )}

        {feedback && (
          <div
            className={`px-3.5 py-2 rounded-xl border text-xs break-words ${
              feedback.kind === 'ok'
                ? 'bg-emerald-500/10 border-emerald-500/25 text-emerald-600 dark:text-emerald-300'
                : 'bg-rose-500/10 border-rose-500/25 text-rose-600 dark:text-rose-300'
            }`}
          >
            {feedback.text}
          </div>
        )}
      </div>
    )
  }

  /* ==================== SIGNED-OUT AUTH VIEW ==================== */
  return (
    <div className="flex-1 overflow-y-auto px-6 py-8 flex flex-col items-center justify-center text-xs">
      <div className="w-full max-w-[340px] space-y-4">
        {mode !== 'reset' && (
          <div
            className={`grid grid-cols-2 p-1 rounded-xl border ${
              isDark ? 'bg-[#15151A] border-white/8' : 'bg-zinc-100 border-black/6'
            }`}
          >
            <button
              type="button"
              onClick={() => {
                setMode('login')
                setTwoFactorToken(null)
                setFeedback(null)
              }}
              className={`h-7.5 rounded-lg font-medium transition cursor-pointer ${
                mode === 'login'
                  ? isDark
                    ? 'bg-white/[0.12] text-white'
                    : 'bg-white text-zinc-900 shadow-2xs'
                  : 'opacity-55 hover:opacity-100'
              }`}
            >
              {tr(lang, 'Sign In', '登录')}
            </button>
            <button
              type="button"
              onClick={() => {
                setMode('register')
                setTwoFactorToken(null)
                setFeedback(null)
              }}
              className={`h-7.5 rounded-lg font-medium transition cursor-pointer ${
                mode === 'register'
                  ? isDark
                    ? 'bg-white/[0.12] text-white'
                    : 'bg-white text-zinc-900 shadow-2xs'
                  : 'opacity-55 hover:opacity-100'
              }`}
            >
              {tr(lang, 'Create Account', '注册')}
            </button>
          </div>
        )}

        {mode === 'login' ? (
          <form onSubmit={(e) => void handleLoginSubmit(e)} className="space-y-3">
            {twoFactorToken ? (
              <div className="space-y-3">
                <div className="flex items-center gap-1.5 font-medium">
                  <KeyRound size={13.5} className="text-indigo-500" />
                  <span>{tr(lang, '2FA Verification', '两步验证')}</span>
                </div>
                <input
                  autoFocus
                  value={twoFactorCode}
                  onChange={(e) => setTwoFactorCode(e.target.value)}
                  placeholder="123456"
                  className={`${inputCls} font-mono tracking-widest text-center`}
                />
                <div className="flex items-center gap-2">
                  <button
                    type="button"
                    onClick={() => {
                      setTwoFactorToken(null)
                      setTwoFactorCode('')
                    }}
                    className="h-9 px-3 rounded-xl border opacity-70 hover:opacity-100 border-black/12 dark:border-white/12 cursor-pointer"
                  >
                    {tr(lang, 'Back', '返回')}
                  </button>
                  <button
                    type="submit"
                    disabled={submitting}
                    className="flex-1 h-9 rounded-xl bg-indigo-600 text-white font-medium hover:bg-indigo-500 disabled:opacity-50 cursor-pointer"
                  >
                    {tr(lang, 'Verify', '确认')}
                  </button>
                </div>
              </div>
            ) : (
              <>
                <input
                  autoFocus
                  value={loginIdentifier}
                  onChange={(e) => setLoginIdentifier(e.target.value)}
                  placeholder={tr(lang, 'Email or account', '邮箱或账号')}
                  className={inputCls}
                />

                <div className="relative flex items-center">
                  <input
                    type={showPassword ? 'text' : 'password'}
                    value={loginPassword}
                    onChange={(e) => setLoginPassword(e.target.value)}
                    placeholder={tr(lang, 'Password', '密码')}
                    className={`${inputCls} pr-9`}
                  />
                  <button
                    type="button"
                    onClick={() => setShowPassword(!showPassword)}
                    className="absolute right-2.5 opacity-50 hover:opacity-100 cursor-pointer"
                  >
                    {showPassword ? <EyeOff size={14} /> : <Eye size={14} />}
                  </button>
                </div>

                <button
                  type="submit"
                  disabled={submitting}
                  className="w-full h-9 rounded-xl bg-indigo-600 text-white font-medium hover:bg-indigo-500 transition disabled:opacity-50 inline-flex items-center justify-center gap-1.5 cursor-pointer"
                >
                  {submitting && <Loader2 size={13.5} className="animate-spin" />}
                  <span>{tr(lang, 'Sign In', '登录')}</span>
                </button>

                <div className="text-center">
                  <button
                    type="button"
                    onClick={() => {
                      setMode('reset')
                      setResetEmail(loginIdentifier.includes('@') ? loginIdentifier : '')
                      setFeedback(null)
                    }}
                    className="text-[11.5px] opacity-50 hover:opacity-100 cursor-pointer"
                  >
                    {tr(lang, 'Forgot password?', '忘记密码？')}
                  </button>
                </div>
              </>
            )}
          </form>
        ) : mode === 'register' ? (
          regStep === 1 ? (
            <form onSubmit={(e) => void handleSendEmailCode(e)} className="space-y-3">
              <input
                autoFocus
                type="email"
                value={regEmail}
                onChange={(e) => handleEmailChange(e.target.value)}
                placeholder="name@example.com"
                className={inputCls}
              />

              {capabilities.registerCaptchaEnabled && captcha?.enabled !== false && (
                <div className="flex items-center gap-2">
                  <input
                    value={regCaptchaCode}
                    onChange={(e) => setRegCaptchaCode(e.target.value.toUpperCase())}
                    placeholder={tr(lang, 'Image code', '图形验证码')}
                    className={`${inputCls} flex-1 font-mono tracking-wider uppercase`}
                  />
                  <button
                    type="button"
                    onClick={() => void loadCaptcha()}
                    title={tr(lang, 'Refresh', '点击刷新')}
                    className={`h-9 w-24 rounded-xl border overflow-hidden flex items-center justify-center shrink-0 cursor-pointer ${
                      isDark ? 'border-white/12 bg-white/95' : 'border-black/10 bg-white'
                    }`}
                  >
                    {loadingCaptcha ? (
                      <Loader2 size={13} className="animate-spin text-zinc-500" />
                    ) : captcha?.captchaImage ? (
                      <img
                        src={captcha.captchaImage}
                        alt="Captcha"
                        className="w-full h-full object-cover select-none"
                      />
                    ) : (
                      <span className="text-[11px] text-zinc-500">{tr(lang, 'Reload', '刷新')}</span>
                    )}
                  </button>
                </div>
              )}

              <button
                type="submit"
                disabled={sendingEmailCode || emailCodeCountdown > 0 || !regEmail.trim()}
                className="w-full h-9 rounded-xl bg-indigo-600 text-white font-medium hover:bg-indigo-500 transition disabled:opacity-50 inline-flex items-center justify-center gap-1.5 cursor-pointer"
              >
                {sendingEmailCode && <Loader2 size={13.5} className="animate-spin" />}
                <span>
                  {emailCodeCountdown > 0
                    ? `${emailCodeCountdown}s`
                    : tr(lang, 'Send Verification Code', '发送邮件验证码')}
                </span>
              </button>

              {emailCodeCountdown > 0 && /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(regEmail.trim()) && (
                <button
                  type="button"
                  onClick={() => {
                    setFeedback(null)
                    setRegStep(2)
                  }}
                  className="w-full text-center text-[11.5px] text-indigo-500 hover:underline cursor-pointer"
                >
                  {tr(lang, 'Enter code →', '填写验证码 →')}
                </button>
              )}
            </form>
          ) : (
            <form onSubmit={(e) => void handleRegisterSubmit(e)} className="space-y-3">
              <div className="px-3 py-2 rounded-xl border flex items-center justify-between gap-2 border-black/8 dark:border-white/10">
                <div className="flex items-center gap-2 min-w-0">
                  <Mail size={13} className="text-indigo-500 shrink-0" />
                  <span className="truncate">{regEmail.trim().toLowerCase()}</span>
                </div>
                <button
                  type="button"
                  onClick={() => {
                    setRegStep(1)
                    setShowResendCaptcha(false)
                    setFeedback(null)
                  }}
                  className="text-[11px] text-indigo-500 hover:underline shrink-0 cursor-pointer"
                >
                  {tr(lang, 'Change', '修改')}
                </button>
              </div>

              <div className="flex items-center gap-2">
                <input
                  autoFocus
                  maxLength={8}
                  autoComplete="one-time-code"
                  value={regEmailCode}
                  onChange={(e) => setRegEmailCode(e.target.value)}
                  placeholder={tr(lang, '6-digit email code', '6 位邮件验证码')}
                  className={`${inputCls} flex-1 font-mono tracking-widest`}
                />
                <button
                  type="button"
                  disabled={sendingEmailCode || emailCodeCountdown > 0}
                  onClick={() => {
                    const needCaptcha =
                      capabilities.registerCaptchaEnabled && captcha?.enabled !== false
                    if (needCaptcha && !showResendCaptcha) {
                      setShowResendCaptcha(true)
                      if (!captcha?.captchaId) void loadCaptcha()
                      return
                    }
                    void handleSendEmailCode()
                  }}
                  className="h-9 px-3 rounded-xl border shrink-0 disabled:opacity-50 border-black/10 dark:border-white/10 cursor-pointer"
                >
                  {emailCodeCountdown > 0 ? `${emailCodeCountdown}s` : tr(lang, 'Resend', '重发')}
                </button>
              </div>

              {showResendCaptcha &&
                emailCodeCountdown === 0 &&
                capabilities.registerCaptchaEnabled &&
                captcha?.enabled !== false && (
                  <div className="flex items-center gap-2">
                    <input
                      value={regCaptchaCode}
                      onChange={(e) => setRegCaptchaCode(e.target.value.toUpperCase())}
                      placeholder={tr(lang, 'Image code', '图形验证码')}
                      className={`${inputCls} flex-1 font-mono uppercase`}
                    />
                    <button
                      type="button"
                      onClick={() => void loadCaptcha()}
                      className="h-9 w-24 rounded-xl border overflow-hidden shrink-0 bg-white border-black/10 cursor-pointer"
                    >
                      {captcha?.captchaImage && (
                        <img src={captcha.captchaImage} alt="" className="w-full h-full object-cover" />
                      )}
                    </button>
                    <button
                      type="button"
                      disabled={sendingEmailCode || !regCaptchaCode.trim()}
                      onClick={() => void handleSendEmailCode()}
                      className="h-9 px-3 rounded-xl bg-indigo-600 text-white shrink-0 disabled:opacity-50 cursor-pointer"
                    >
                      {tr(lang, 'Send', '发送')}
                    </button>
                  </div>
                )}

              {regEmail.trim().length > 20 && (
                <input
                  value={regUsername}
                  maxLength={20}
                  onChange={(e) => {
                    setRegUsernameTouched(true)
                    setRegUsername(e.target.value)
                  }}
                  placeholder={tr(lang, 'Username (optional)', '短用户名（可选）')}
                  className={`${inputCls} font-mono`}
                />
              )}

              <input
                type={showPassword ? 'text' : 'password'}
                value={regPassword}
                onChange={(e) => setRegPassword(e.target.value)}
                placeholder={tr(lang, 'Password (8+ chars)', '设置密码（至少 8 位）')}
                className={inputCls}
              />

              <input
                type={showPassword ? 'text' : 'password'}
                value={regConfirmPassword}
                onChange={(e) => setRegConfirmPassword(e.target.value)}
                placeholder={tr(lang, 'Confirm password', '确认密码')}
                className={inputCls}
              />

              <button
                type="submit"
                disabled={submitting}
                className="w-full h-9 rounded-xl bg-indigo-600 text-white font-medium hover:bg-indigo-500 transition disabled:opacity-50 inline-flex items-center justify-center gap-1.5 cursor-pointer"
              >
                {submitting ? (
                  <Loader2 size={13.5} className="animate-spin" />
                ) : (
                  <CheckCircle2 size={13.5} />
                )}
                <span>{tr(lang, 'Create Account', '完成注册')}</span>
              </button>
            </form>
          )
        ) : (
          <form onSubmit={(e) => void handleResetSubmit(e)} className="space-y-3">
            <div className="font-medium text-sm text-center pb-1">
              {tr(lang, 'Reset Password', '重置密码')}
            </div>
            <input
              autoFocus
              type="email"
              value={resetEmail}
              onChange={(e) => setResetEmail(e.target.value)}
              placeholder="name@example.com"
              className={inputCls}
            />
            <div className="flex items-center gap-2">
              <button
                type="button"
                onClick={() => {
                  setMode('login')
                  setFeedback(null)
                }}
                className="h-9 px-3.5 rounded-xl border opacity-70 hover:opacity-100 border-black/10 dark:border-white/10 cursor-pointer"
              >
                {tr(lang, 'Back', '返回')}
              </button>
              <button
                type="submit"
                disabled={submitting}
                className="flex-1 h-9 rounded-xl bg-indigo-600 text-white font-medium hover:bg-indigo-500 disabled:opacity-50 cursor-pointer"
              >
                {tr(lang, 'Send Link', '发送重置邮件')}
              </button>
            </div>
          </form>
        )}

        {feedback && (
          <div
            className={`px-3 py-2 rounded-xl border break-words ${
              feedback.kind === 'ok'
                ? 'bg-emerald-500/10 border-emerald-500/25 text-emerald-600 dark:text-emerald-300'
                : 'bg-rose-500/10 border-rose-500/25 text-rose-600 dark:text-rose-300'
            }`}
          >
            {feedback.text}
          </div>
        )}
      </div>
    </div>
  )
}
