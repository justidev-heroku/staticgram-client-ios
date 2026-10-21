package org.telegram.ui.Components;

import static org.telegram.messenger.AndroidUtilities.dp;

import android.animation.Animator;
import android.animation.AnimatorListenerAdapter;
import android.animation.ValueAnimator;
import android.content.Context;
import android.content.res.Configuration;
import android.graphics.Canvas;
import android.graphics.drawable.Drawable;
import android.os.Build;
import android.provider.Settings;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;

import androidx.annotation.NonNull;
import androidx.core.content.ContextCompat;

import org.telegram.messenger.FileLog;
import org.telegram.messenger.R;

/**
 * StaticGram: launch animation for Android < 12 (Android 12+ uses the animated splash icon
 * staticgram_splash_anim from the theme). The starting window shows staticgram_launch_bg
 * (solid white/black + centered 96x78dp logo); this view repeats exactly that frame on top of the
 * already created UI and then plays a short exit: the logo pops (1 -> 1.12) and zooms through
 * while the background fades, revealing the app. Nothing waits for it — the UI below is live and
 * the view does not take touches. Skipped when system animations are off.
 */
public class StaticGramLaunchSplash extends View {

    private static final long DURATION = 560;
    private static boolean shownInProcess;

    public static void attach(FrameLayout parent, boolean restored) {
        if (Build.VERSION.SDK_INT >= 31 || restored || shownInProcess || parent == null) {
            return;
        }
        shownInProcess = true;
        try {
            final float scale = Settings.Global.getFloat(parent.getContext().getContentResolver(), Settings.Global.ANIMATOR_DURATION_SCALE, 1f);
            if (scale <= 0f) {
                return;
            }
            parent.addView(new StaticGramLaunchSplash(parent.getContext()), new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        } catch (Exception e) {
            FileLog.e(e);
        }
    }

    private final Drawable logo;
    private final int backgroundColor;
    private final int[] loc = new int[2];
    private ValueAnimator animator;
    private float t;

    private StaticGramLaunchSplash(Context context) {
        super(context);
        final boolean night = (context.getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
        backgroundColor = night ? 0xFF000000 : 0xFFFFFFFF;
        Drawable d = ContextCompat.getDrawable(context, R.drawable.staticgram_logo);
        logo = d != null ? d.mutate() : null;
        setWillNotDraw(false);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
    }

    @Override
    protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        // start on the first drawn frame so the visible part is the animation, not layout time
        getViewTreeObserver().addOnPreDrawListener(new android.view.ViewTreeObserver.OnPreDrawListener() {
            @Override
            public boolean onPreDraw() {
                getViewTreeObserver().removeOnPreDrawListener(this);
                start();
                return true;
            }
        });
    }

    private void start() {
        if (animator != null) return;
        animator = ValueAnimator.ofFloat(0, 1);
        animator.setDuration(DURATION);
        animator.addUpdateListener(a -> {
            t = (float) a.getAnimatedValue();
            invalidate();
        });
        animator.addListener(new AnimatorListenerAdapter() {
            @Override
            public void onAnimationEnd(Animator animation) {
                remove();
            }

            @Override
            public void onAnimationCancel(Animator animation) {
                remove();
            }
        });
        animator.start();
    }

    private void remove() {
        if (getParent() instanceof ViewGroup) {
            ((ViewGroup) getParent()).removeView(this);
        }
    }

    @Override
    protected void onDetachedFromWindow() {
        super.onDetachedFromWindow();
        if (animator != null) {
            animator.removeAllListeners();
            animator.cancel();
        }
    }

    @Override
    protected void onDraw(@NonNull Canvas canvas) {
        // phase 1 (0..0.3): logo pops to 1.12; phase 2 (0.3..1): zoom-through + fade, background fades
        final float p2 = Math.max(0f, (t - 0.3f) / 0.7f);
        final float bgAlpha = 1f - CubicBezierInterpolator.EASE_IN.getInterpolation(Math.min(1f, p2 * 1.15f));
        if (bgAlpha > 0) {
            canvas.drawColor((backgroundColor & 0x00FFFFFF) | ((int) (0xFF * bgAlpha) << 24));
        }
        if (logo == null) return;
        final float logoScale;
        if (t < 0.3f) {
            logoScale = 1f + 0.12f * CubicBezierInterpolator.EASE_OUT.getInterpolation(t / 0.3f);
        } else {
            logoScale = 1.12f + 1.6f * CubicBezierInterpolator.EASE_IN.getInterpolation(p2);
        }
        final float logoAlpha = 1f - CubicBezierInterpolator.EASE_OUT.getInterpolation(Math.min(1f, p2 * 1.4f));
        if (logoAlpha <= 0) return;

        // same place as in the starting window: centered in the whole window
        final View root = getRootView();
        getLocationInWindow(loc);
        final float cx = (root != null ? root.getWidth() : getWidth()) / 2f - loc[0];
        final float cy = (root != null ? root.getHeight() : getHeight()) / 2f - loc[1];
        final int w = dp(96), h = dp(78);
        logo.setBounds((int) (cx - w / 2f), (int) (cy - h / 2f), (int) (cx + w / 2f), (int) (cy + h / 2f));
        logo.setAlpha((int) (0xFF * logoAlpha));
        canvas.save();
        canvas.scale(logoScale, logoScale, cx, cy);
        logo.draw(canvas);
        canvas.restore();
    }
}
