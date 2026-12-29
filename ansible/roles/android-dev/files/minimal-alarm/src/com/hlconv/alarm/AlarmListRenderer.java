package com.hlconv.alarm;

import android.content.Context;
import android.view.LayoutInflater;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.Switch;
import android.widget.TextView;
import java.util.List;

/** Renders alarm rows and dividers into the main alarm list container. */
public final class AlarmListRenderer {
    /** Callbacks for toggling or deleting a rendered alarm row. */
    public interface OnAlarmActionListener {
        void onToggle(AlarmItem item, boolean enabled);
        void onDelete(AlarmItem item);
    }

    private static final int DIVIDER_COLOR = 0x33888888;

    private final Context context;
    private final LinearLayout container;
    private final TextView emptyView;
    private final OnAlarmActionListener listener;

    public AlarmListRenderer(
            Context context,
            LinearLayout container,
            TextView emptyView,
            OnAlarmActionListener listener) {
        this.context = context;
        this.container = container;
        this.emptyView = emptyView;
        this.listener = listener;
    }

    /** Draw all alarm rows, or show the empty message when there are none. */
    public void render(List<AlarmItem> alarms) {
        container.removeAllViews();
        if (alarms.isEmpty()) {
            emptyView.setVisibility(View.VISIBLE);
            container.setVisibility(View.GONE);
            return;
        }
        emptyView.setVisibility(View.GONE);
        container.setVisibility(View.VISIBLE);

        LayoutInflater inflater = LayoutInflater.from(context);
        float density = context.getResources().getDisplayMetrics().density;
        int dividerHeight = Math.max(1, Math.round(density));

        for (int i = 0; i < alarms.size(); i++) {
            if (i > 0) {
                View divider = new View(context);
                divider.setLayoutParams(new LinearLayout.LayoutParams(
                        LinearLayout.LayoutParams.MATCH_PARENT,
                        dividerHeight));
                divider.setBackgroundColor(DIVIDER_COLOR);
                container.addView(divider);
            }

            AlarmItem item = alarms.get(i);
            View row = inflater.inflate(R.layout.item_alarm, container, false);
            TextView timeView = row.findViewById(R.id.tv_alarm_time);
            TextView labelView = row.findViewById(R.id.tv_alarm_label);
            Switch toggle = row.findViewById(R.id.switch_alarm);
            Button deleteButton = row.findViewById(R.id.btn_delete);

            timeView.setText(item.formattedTime());
            String displayLabel = formatDisplayLabel(item);
            if (displayLabel.isEmpty()) {
                labelView.setVisibility(View.GONE);
                labelView.setText("");
            } else {
                labelView.setVisibility(View.VISIBLE);
                labelView.setText(displayLabel);
            }

            toggle.setChecked(item.enabled);
            toggle.setOnCheckedChangeListener((buttonView, isChecked) ->
                    listener.onToggle(item, isChecked));
            deleteButton.setOnClickListener(v -> listener.onDelete(item));
            container.addView(row);
        }
    }

    private String formatDisplayLabel(AlarmItem item) {
        if (!item.isFromJournal()) {
            return item.label;
        }
        if (item.label.isEmpty()) {
            return context.getString(R.string.label_journal_only);
        }
        return context.getString(R.string.label_journal_with_text, item.label);
    }
}
