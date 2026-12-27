package com.example.ui.screens

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Logout
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Assessment
import androidx.compose.material.icons.rounded.CloudSync
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material.icons.rounded.Save
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material.icons.rounded.WarningAmber
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.example.data.BreakSlot
import com.example.data.CanteenOrder
import com.example.data.CustomerType
import com.example.data.ImageGroup
import com.example.data.MenuItem
import com.example.data.MenuSeedCatalog
import com.example.data.MerchantSettings
import com.example.data.OrderStatus
import com.example.data.SlotStatus
import com.example.data.VerificationAudit
import com.example.ui.components.CampusQrPosterCard
import com.example.ui.theme.StatusConfirmed
import com.example.ui.theme.StatusConfirmedBg
import com.example.ui.theme.StatusSuspicious
import com.example.ui.theme.StatusSuspiciousBg
import com.example.ui.theme.StatusUnverified
import com.example.ui.theme.StatusUnverifiedBg

import android.Manifest
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import androidx.compose.material.icons.rounded.Language
import androidx.compose.material.icons.rounded.NotificationsActive
import androidx.compose.material.icons.rounded.Share
import androidx.compose.ui.platform.LocalContext
import com.example.data.CentralSyncState
import com.example.data.ExpenseEntry
import com.example.data.InventoryIngredient
import com.example.data.SyncStatus
import com.example.data.WorkloadEngine
import com.example.notifications.CanteenNotificationHelper
import com.example.notifications.OpsAlertType

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun OwnerMenuSlotsScreen(
    dishes: List<MenuItem>,
    slots: List<BreakSlot>,
    menuIsSeededInCloud: Boolean,
    onSeedCatalog: () -> Unit,
    onToggleDish: (itemId: String, available: Boolean) -> Unit,
    onSaveDish: (
        id: String?, name: String, category: String, description: String,
        priceInr: Int, prepMinutes: Int, imageGroup: ImageGroup,
        jainAvailable: Boolean, bestseller: Boolean, available: Boolean
    ) -> Unit,
    onDeleteDish: (itemId: String) -> Unit,
    onToggleSlot: (slotId: String, open: Boolean) -> Unit,
    onSetSlotStatus: (slotId: String, status: SlotStatus) -> Unit = { id, st -> onToggleSlot(id, st == SlotStatus.OPEN) },
    modifier: Modifier = Modifier,
) {
    var search by remember { mutableStateOf("") }
    var showAddDialog by remember { mutableStateOf(false) }
    var editingDish by remember { mutableStateOf<MenuItem?>(null) }
    var dishToDelete by remember { mutableStateOf<MenuItem?>(null) }

    val filtered = remember(dishes, search) {
        val q = search.trim().lowercase()
        if (q.isEmpty()) dishes else dishes.filter {
            it.name.lowercase().contains(q) || it.category.lowercase().contains(q)
        }
    }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item(key = "seed_card") {
            Card(
                shape = RoundedCornerShape(20.dp),
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.primaryContainer),
            ) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(
                        if (menuIsSeededInCloud) "Menu Live (${dishes.size} dishes · 84 options)" else "Load Default 84-Option Menu",
                        style = MaterialTheme.typography.titleMedium,
                        color = MaterialTheme.colorScheme.onPrimaryContainer,
                    )
                    Text(
                        "Resets or syncs all 77 dishes (84 priced variants) across 14 categories and unlimited class-break pickup slots.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onPrimaryContainer.copy(alpha = 0.85f),
                    )
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Button(
                            onClick = onSeedCatalog,
                            shape = RoundedCornerShape(12.dp),
                            modifier = Modifier.testTag("seed_catalog_button"),
                        ) {
                            Icon(Icons.Rounded.CloudSync, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(6.dp))
                            Text("Reset / Sync Default Menu")
                        }
                        Button(
                            onClick = { showAddDialog = true },
                            shape = RoundedCornerShape(12.dp),
                            modifier = Modifier.testTag("add_dish_button"),
                        ) {
                            Icon(Icons.Rounded.Add, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(4.dp))
                            Text("Add New Dish")
                        }
                    }
                }
            }
        }

        item(key = "slots_header") {
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text("Class-Break Pickup Slots (Unlimited ∞)", style = MaterialTheme.typography.titleLarge)
                Text(
                    "Automatic order-count closure is disabled. Pause or close manually; existing confirmed orders remain valid.",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }

        items(slots, key = { "owner_slot_${it.id}" }) { slot ->
            val currentStatus = slot.parsedStatus()
            Card(
                shape = RoundedCornerShape(16.dp),
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 14.dp, vertical = 10.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text("${slot.label} · ${slot.department}", style = MaterialTheme.typography.titleSmall)
                            Text(
                                "${slot.windowText} · Limit: ${slot.orderLimitLabel()}",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        Switch(
                            checked = currentStatus == SlotStatus.OPEN,
                            enabled = menuIsSeededInCloud,
                            onCheckedChange = { onSetSlotStatus(slot.id, if (it) SlotStatus.OPEN else SlotStatus.MANUALLY_PAUSED) },
                        )
                    }
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        items(
                            listOf(
                                SlotStatus.OPEN to "Open",
                                SlotStatus.MANUALLY_PAUSED to "Paused",
                                SlotStatus.HOLIDAY to "Holiday",
                                SlotStatus.CLOSED to "Closed",
                            )
                        ) { (st, lbl) ->
                            FilterChip(
                                selected = currentStatus == st,
                                onClick = { onSetSlotStatus(slot.id, st) },
                                label = { Text(lbl) },
                            )
                        }
                    }
                }
            }
        }

        item(key = "menu_header") {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text("Digital Menu (${filtered.size} dishes)", style = MaterialTheme.typography.titleLarge)
                    OutlinedButton(
                        onClick = { showAddDialog = true },
                        shape = RoundedCornerShape(12.dp),
                        modifier = Modifier.testTag("add_dish_header_button"),
                    ) {
                        Icon(Icons.Rounded.Add, contentDescription = null, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(4.dp))
                        Text("Add Dish")
                    }
                }
                OutlinedTextField(
                    value = search,
                    onValueChange = { search = it },
                    placeholder = { Text("Filter dishes or categories...") },
                    singleLine = true,
                    shape = RoundedCornerShape(14.dp),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }

        items(filtered, key = { "owner_dish_${it.id}" }) { dish ->
            Card(
                shape = RoundedCornerShape(16.dp),
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
                modifier = Modifier.clickable { editingDish = dish },
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 14.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text(dish.name, style = MaterialTheme.typography.titleSmall)
                        Text(
                            "${dish.category} · ₹${dish.priceInr} · ${dish.prepMinutes}m",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        IconButton(
                            onClick = { editingDish = dish },
                            modifier = Modifier.testTag("edit_dish_${dish.id}"),
                        ) {
                            Icon(
                                Icons.Rounded.Edit,
                                contentDescription = "Edit ${dish.name} & price",
                                tint = MaterialTheme.colorScheme.primary,
                            )
                        }
                        IconButton(
                            onClick = { dishToDelete = dish },
                            modifier = Modifier.testTag("delete_dish_${dish.id}"),
                        ) {
                            Icon(
                                Icons.Rounded.DeleteOutline,
                                contentDescription = "Delete ${dish.name}",
                                tint = StatusSuspicious,
                            )
                        }
                        Switch(
                            checked = dish.available,
                            onCheckedChange = { onToggleDish(dish.id, it) },
                        )
                    }
                }
            }
        }
    }

    if (showAddDialog) {
        DishEditorDialog(
            initialDish = null,
            onDismiss = { showAddDialog = false },
            onSave = { name, cat, desc, price, prep, grp, jain, best, avail ->
                onSaveDish(null, name, cat, desc, price, prep, grp, jain, best, avail)
                showAddDialog = false
            },
        )
    }

    editingDish?.let { target ->
        DishEditorDialog(
            initialDish = target,
            onDismiss = { editingDish = null },
            onSave = { name, cat, desc, price, prep, grp, jain, best, avail ->
                onSaveDish(target.id, name, cat, desc, price, prep, grp, jain, best, avail)
                editingDish = null
            },
        )
    }

    dishToDelete?.let { dish ->
        AlertDialog(
            onDismissRequest = { dishToDelete = null },
            title = { Text("Delete ${dish.name}?") },
            text = { Text("This removes the dish from the live campus menu.") },
            confirmButton = {
                Button(
                    onClick = {
                        onDeleteDish(dish.id)
                        dishToDelete = null
                    }
                ) { Text("Delete") }
            },
            dismissButton = {
                TextButton(onClick = { dishToDelete = null }) { Text("Cancel") }
            },
        )
    }
}

@Composable
private fun DishEditorDialog(
    initialDish: MenuItem?,
    onDismiss: () -> Unit,
    onSave: (String, String, String, Int, Int, ImageGroup, Boolean, Boolean, Boolean) -> Unit,
) {
    val isEdit = initialDish != null
    var name by remember(initialDish?.id) { mutableStateOf(initialDish?.name.orEmpty()) }
    var category by remember(initialDish?.id) {
        mutableStateOf(initialDish?.category?.takeIf { it.isNotBlank() } ?: MenuSeedCatalog.CATEGORIES.first())
    }
    var description by remember(initialDish?.id) { mutableStateOf(initialDish?.description.orEmpty()) }
    var price by remember(initialDish?.id) { mutableStateOf((initialDish?.priceInr ?: 60L).toString()) }
    var prep by remember(initialDish?.id) { mutableStateOf((initialDish?.prepMinutes ?: 8L).toString()) }
    var imageGroup by remember(initialDish?.id) { mutableStateOf(initialDish?.parsedImageGroup() ?: ImageGroup.SNACKS) }
    var jain by remember(initialDish?.id) { mutableStateOf(initialDish?.jainAvailable ?: true) }
    var best by remember(initialDish?.id) { mutableStateOf(initialDish?.bestseller ?: false) }
    var available by remember(initialDish?.id) { mutableStateOf(initialDish?.available ?: true) }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(if (isEdit) "Edit Dish & Price" else "Add Menu Dish") },
        text = {
            Column(
                modifier = Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                OutlinedTextField(
                    value = name,
                    onValueChange = { name = it },
                    label = { Text("Dish Name") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth().testTag("dish_name_input"),
                )
                LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    items(MenuSeedCatalog.CATEGORIES) { c ->
                        FilterChip(selected = category == c, onClick = { category = c }, label = { Text(c) })
                    }
                }
                OutlinedTextField(
                    value = description,
                    onValueChange = { description = it },
                    label = { Text("Short Description") },
                    maxLines = 2,
                    modifier = Modifier.fillMaxWidth(),
                )
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = price,
                        onValueChange = { price = it.filter(Char::isDigit).take(4) },
                        label = { Text("Price ₹") },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                        modifier = Modifier.weight(1f).testTag("dish_price_input"),
                    )
                    OutlinedTextField(
                        value = prep,
                        onValueChange = { prep = it.filter(Char::isDigit).take(3) },
                        label = { Text("Prep min") },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                        modifier = Modifier.weight(1f),
                    )
                }
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    listOf(-10, -5, 5, 10).forEach { delta ->
                        FilterChip(
                            selected = false,
                            onClick = {
                                val next = ((price.toIntOrNull() ?: 0) + delta).coerceIn(1, 5000)
                                price = next.toString()
                            },
                            label = { Text(if (delta > 0) "+₹$delta" else "-₹${-delta}") },
                        )
                    }
                }
                LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    items(ImageGroup.entries) { grp ->
                        FilterChip(
                            selected = imageGroup == grp,
                            onClick = { imageGroup = grp },
                            label = { Text(grp.name.lowercase().replaceFirstChar { it.uppercase() }) },
                        )
                    }
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween, modifier = Modifier.fillMaxWidth()) {
                    Text("Available")
                    Switch(checked = available, onCheckedChange = { available = it })
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween, modifier = Modifier.fillMaxWidth()) {
                    Text("Jain Option")
                    Switch(checked = jain, onCheckedChange = { jain = it })
                }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween, modifier = Modifier.fillMaxWidth()) {
                    Text("Bestseller")
                    Switch(checked = best, onCheckedChange = { best = it })
                }
            }
        },
        confirmButton = {
            Button(
                enabled = name.isNotBlank() && (price.toIntOrNull() ?: 0) > 0,
                onClick = {
                    onSave(
                        name,
                        category,
                        description.ifBlank { "Fresh campus special." },
                        price.toIntOrNull() ?: 60,
                        prep.toIntOrNull() ?: 8,
                        imageGroup,
                        jain,
                        best,
                        available,
                    )
                },
                modifier = Modifier.testTag("save_dish_button"),
            ) { Text(if (isEdit) "Save Update" else "Add Dish") }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}

@Composable
fun OwnerAdminScreen(
    orders: List<CanteenOrder>,
    auditLogs: List<VerificationAudit>,
    inventory: List<InventoryIngredient> = emptyList(),
    expenses: List<ExpenseEntry> = emptyList(),
    settings: MerchantSettings,
    adminUsername: String,
    isUsingDefaultPassword: Boolean,
    onVerifyAndCollectOrder: (orderId: String) -> Unit,
    onSaveSettings: (
        name: String,
        upiVpa: String,
        open: Boolean,
        announcement: String,
        openingHours: String,
        slotDurationMinutes: Long,
        configuredStations: Int,
        activeStaffCount: Int,
        prepThroughputPerHour: Int,
        morningAdvanceOrderingEnabled: Boolean,
    ) -> Unit,
    onSaveInventory: (id: String?, name: String, unit: String, stock: Double, threshold: Double, supplier: String) -> Unit = { _, _, _, _, _, _ -> },
    onDeleteInventory: (id: String) -> Unit = {},
    onAddExpense: (category: String, description: String, amountInr: Double) -> Unit = { _, _, _ -> },
    onDeleteExpense: (id: String) -> Unit = {},
    onChangeAdminPassword: (currentPassword: String, newPassword: String, confirmPassword: String) -> Unit,
    onLogoutAdmin: () -> Unit,
    syncState: CentralSyncState = CentralSyncState(),
    onSaveRemoteEndpoints: (apiUrl: String, websiteUrl: String) -> Unit = { _, _ -> },
    onCheckBackendHealth: () -> Unit = {},
    onNavigateToMenu: () -> Unit = {},
    onToggleCanteenOpen: (Boolean) -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    var tokenQuery by remember { mutableStateOf("") }
    var pinQuery by remember { mutableStateOf("") }
    var verifyResult by remember { mutableStateOf<Pair<Boolean, String>?>(null) }

    var apiUrlInput by remember(syncState.apiBaseUrl) { mutableStateOf(syncState.apiBaseUrl) }
    var webUrlInput by remember(syncState.publicWebsiteUrl) { mutableStateOf(syncState.publicWebsiteUrl) }
    var hasNotifPermission by remember {
        mutableStateOf(CanteenNotificationHelper.hasNotificationPermission(context))
    }
    val notifPermLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission()
    ) { granted ->
        hasNotifPermission = granted
        Toast.makeText(
            context,
            if (granted) "Operational alerts enabled (lock-screen private)." else "Notification permission denied.",
            Toast.LENGTH_SHORT,
        ).show()
    }

    var canteenName by remember { mutableStateOf(settings.canteenName) }
    var upiVpa by remember { mutableStateOf(settings.upiVpa) }
    var canteenOpen by remember { mutableStateOf(settings.canteenOpen) }
    var morningAdvance by remember { mutableStateOf(settings.morningAdvanceOrderingEnabled) }
    var announcement by remember { mutableStateOf(settings.announcement) }
    var openingHours by remember { mutableStateOf(settings.openingHours) }
    var slotDuration by remember { mutableStateOf(settings.slotDurationMinutes.toString()) }
    var stationsInput by remember { mutableStateOf(settings.configuredStations.toString()) }
    var staffCountInput by remember { mutableStateOf(settings.activeStaffCount.toString()) }
    var throughputInput by remember { mutableStateOf(settings.prepThroughputPerHour.toString()) }

    var ingName by remember { mutableStateOf("") }
    var ingUnit by remember { mutableStateOf("kg") }
    var ingStock by remember { mutableStateOf("") }
    var ingLow by remember { mutableStateOf("") }

    var expCategory by remember { mutableStateOf("Ingredients") }
    var expDesc by remember { mutableStateOf("") }
    var expAmount by remember { mutableStateOf("") }

    var currentPassword by remember { mutableStateOf("") }
    var newPassword by remember { mutableStateOf("") }
    var confirmPassword by remember { mutableStateOf("") }
    var showPasswords by remember { mutableStateOf(false) }

    LaunchedEffect(settings) {
        canteenName = settings.canteenName
        upiVpa = settings.upiVpa
        canteenOpen = settings.canteenOpen
        morningAdvance = settings.morningAdvanceOrderingEnabled
        announcement = settings.announcement
        openingHours = settings.openingHours
        slotDuration = settings.slotDurationMinutes.toString()
        stationsInput = settings.configuredStations.toString()
        staffCountInput = settings.activeStaffCount.toString()
        throughputInput = settings.prepThroughputPerHour.toString()
    }

    val confirmedTotal = remember(orders) { orders.filter { it.merchantConfirmed }.sumOf { it.totalAmountInr } }
    val collectedCount = remember(orders) { orders.count { it.parsedOrderStatus() == OrderStatus.COLLECTED } }
    val studentCount = remember(orders) { orders.count { it.parsedCustomerType() == CustomerType.STUDENT } }
    val facultyCount = remember(orders) { orders.count { it.parsedCustomerType() == CustomerType.FACULTY_STAFF } }
    val visitorCount = remember(orders) { orders.count { it.parsedCustomerType() == CustomerType.VISITOR } }
    val totalExpensesInr = remember(expenses) { expenses.sumOf { it.amountPaise } / 100.0 }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        item(key = "website_control_centre") {
            val liveWebUrl = syncState.publicWebsiteUrl.trim()
            val hasLiveUrl = liveWebUrl.startsWith("https://")
            Card(
                shape = RoundedCornerShape(20.dp),
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
                modifier = Modifier.testTag("website_control_centre_card"),
            ) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Icon(Icons.Rounded.Language, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
                        Column {
                            Text("Website Control Centre", style = MaterialTheme.typography.titleMedium)
                            Text(
                                text = if (hasLiveUrl) liveWebUrl else "Production URL — pending Vercel deployment",
                                style = MaterialTheme.typography.bodySmall,
                                color = if (hasLiveUrl) StatusConfirmed else StatusUnverified,
                            )
                        }
                    }
                    Text(
                        "Customers scan the physical canteen QR to order on the independent Vercel website (/website). No customer login or app install required.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Button(
                            onClick = {
                                if (hasLiveUrl) {
                                    context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(liveWebUrl)))
                                } else {
                                    Toast.makeText(context, "Deploy /website to Vercel and save its HTTPS URL below.", Toast.LENGTH_SHORT).show()
                                }
                            },
                            modifier = Modifier.weight(1f).height(48.dp).testTag("open_customer_website_btn"),
                            shape = RoundedCornerShape(12.dp),
                        ) {
                            Icon(Icons.AutoMirrored.Rounded.OpenInNew, contentDescription = null, modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(6.dp))
                            Text("Open Site")
                        }
                        OutlinedButton(
                            onClick = {
                                if (hasLiveUrl) {
                                    val share = Intent(Intent.ACTION_SEND).apply {
                                        type = "text/plain"
                                        putExtra(Intent.EXTRA_TEXT, "Order food at Swaminarayan University Smart Canteen: $liveWebUrl")
                                    }
                                    context.startActivity(Intent.createChooser(share, "Share ordering website"))
                                } else {
                                    Toast.makeText(context, "Save the live HTTPS website URL before sharing.", Toast.LENGTH_SHORT).show()
                                }
                            },
                            modifier = Modifier.weight(1f).height(48.dp).testTag("share_customer_website_btn"),
                            shape = RoundedCornerShape(12.dp),
                        ) {
                            Icon(Icons.Rounded.Share, contentDescription = null, modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(6.dp))
                            Text("Share Link")
                        }
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            if (settings.canteenOpen) "Website Ordering: Open (∞ pre-orders)" else "Website Ordering: Paused",
                            style = MaterialTheme.typography.bodySmall,
                            fontWeight = FontWeight.SemiBold,
                        )
                        Switch(
                            checked = settings.canteenOpen,
                            onCheckedChange = onToggleCanteenOpen,
                            modifier = Modifier.testTag("website_ordering_toggle"),
                        )
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedButton(
                            onClick = onNavigateToMenu,
                            modifier = Modifier.weight(1f).height(48.dp),
                            shape = RoundedCornerShape(12.dp),
                        ) { Text("Live Menu & Slots") }
                        OutlinedButton(
                            onClick = {
                                if (hasLiveUrl) {
                                    val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                                    cm.setPrimaryClip(ClipData.newPlainText("Smart Canteen Website URL", liveWebUrl))
                                    Toast.makeText(context, "Copied website link", Toast.LENGTH_SHORT).show()
                                } else {
                                    Toast.makeText(context, "No deployed website URL configured yet.", Toast.LENGTH_SHORT).show()
                                }
                            },
                            modifier = Modifier.weight(1f).height(48.dp),
                            shape = RoundedCornerShape(12.dp),
                        ) { Text("Copy URL") }
                    }
                }
            }
        }

        item(key = "token_verifier") {
            Card(
                shape = RoundedCornerShape(20.dp),
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
            ) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Icon(Icons.Rounded.QrCodeScanner, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
                        Text("Verify Collection Token", style = MaterialTheme.typography.titleMedium)
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedTextField(
                            value = tokenQuery,
                            onValueChange = { tokenQuery = it.uppercase().take(10) },
                            label = { Text("Token (SC-1234)") },
                            singleLine = true,
                            modifier = Modifier.weight(1f).testTag("verify_token_input"),
                        )
                        OutlinedTextField(
                            value = pinQuery,
                            onValueChange = { pinQuery = it.filter(Char::isDigit).take(4) },
                            label = { Text("4-Digit PIN") },
                            singleLine = true,
                            modifier = Modifier.weight(0.8f).testTag("verify_pin_input"),
                        )
                    }
                    Button(
                        onClick = {
                            val match = orders.firstOrNull {
                                it.tokenCode.equals(tokenQuery.trim(), ignoreCase = true) &&
                                    it.pickupPin == pinQuery.trim()
                            }
                            verifyResult = when {
                                match == null -> false to "No matching order for token/PIN."
                                match.parsedOrderStatus() == OrderStatus.COLLECTED -> false to "${match.tokenCode} was already collected."
                                match.parsedOrderStatus() == OrderStatus.REJECTED -> false to "${match.tokenCode} is rejected."
                                else -> {
                                    onVerifyAndCollectOrder(match.id)
                                    true to "Verified ${match.tokenCode} (${match.studentName}) · Marked COLLECTED!"
                                }
                            }
                        },
                        modifier = Modifier.fillMaxWidth().height(48.dp).testTag("verify_collect_button"),
                        shape = RoundedCornerShape(12.dp),
                    ) { Text("Verify & Complete Pickup") }

                    verifyResult?.let { (ok, msg) ->
                        Surface(
                            color = if (ok) StatusConfirmedBg else StatusSuspiciousBg,
                            shape = RoundedCornerShape(10.dp),
                        ) {
                            Text(
                                msg,
                                color = if (ok) StatusConfirmed else StatusSuspicious,
                                style = MaterialTheme.typography.bodySmall,
                                fontWeight = FontWeight.SemiBold,
                                modifier = Modifier.fillMaxWidth().padding(10.dp),
                            )
                        }
                    }
                }
            }
        }

        item(key = "merchant_settings_card") {
            Card(
                shape = RoundedCornerShape(20.dp),
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
            ) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("Canteen & Paytm UPI Settings", style = MaterialTheme.typography.titleMedium)
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text("Accepting Orders (Open)")
                        Switch(checked = canteenOpen, onCheckedChange = { canteenOpen = it })
                    }
                    OutlinedTextField(value = canteenName, onValueChange = { canteenName = it }, label = { Text("Merchant Display Name") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                    OutlinedTextField(value = upiVpa, onValueChange = { upiVpa = it }, label = { Text("Paytm UPI ID (VPA)") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                    OutlinedTextField(value = openingHours, onValueChange = { openingHours = it }, label = { Text("Opening Hours") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text("Morning Advance Ordering (∞)")
                        Switch(checked = morningAdvance, onCheckedChange = { morningAdvance = it })
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedTextField(
                            value = slotDuration,
                            onValueChange = { slotDuration = it.filter(Char::isDigit).take(3) },
                            label = { Text("Slot min") },
                            singleLine = true,
                            modifier = Modifier.weight(1f),
                        )
                        OutlinedTextField(
                            value = stationsInput,
                            onValueChange = { stationsInput = it.filter(Char::isDigit).take(2) },
                            label = { Text("Stations") },
                            singleLine = true,
                            modifier = Modifier.weight(1f),
                        )
                        OutlinedTextField(
                            value = staffCountInput,
                            onValueChange = { staffCountInput = it.filter(Char::isDigit).take(2) },
                            label = { Text("Staff") },
                            singleLine = true,
                            modifier = Modifier.weight(1f),
                        )
                    }
                    OutlinedTextField(
                        value = throughputInput,
                        onValueChange = { throughputInput = it.filter(Char::isDigit).take(4) },
                        label = { Text("Measured Throughput (items/hr, 0 = unset)") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    OutlinedTextField(value = announcement, onValueChange = { announcement = it }, label = { Text("Live Campus Banner") }, maxLines = 2, modifier = Modifier.fillMaxWidth())
                    Button(
                        onClick = {
                            onSaveSettings(
                                canteenName,
                                upiVpa,
                                canteenOpen,
                                announcement,
                                openingHours.ifBlank { "08:00 AM – 05:00 PM" },
                                slotDuration.toLongOrNull()?.coerceIn(5L, 120L) ?: 15L,
                                stationsInput.toIntOrNull()?.coerceIn(1, 20) ?: 2,
                                staffCountInput.toIntOrNull()?.coerceIn(1, 50) ?: 3,
                                throughputInput.toIntOrNull()?.coerceIn(0, 5000) ?: 0,
                                morningAdvance,
                            )
                        },
                        modifier = Modifier.fillMaxWidth().height(50.dp).testTag("save_settings_button"),
                        shape = RoundedCornerShape(14.dp),
                    ) {
                        Icon(Icons.Rounded.Save, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(8.dp))
                        Text("Save Website & Operations Settings")
                    }
                }
            }
        }

        item(key = "inventory_card") {
            Card(
                shape = RoundedCornerShape(20.dp),
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
            ) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Ingredient Inventory (${inventory.count { it.isLowStock }} low stock)", style = MaterialTheme.typography.titleMedium)
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        OutlinedTextField(value = ingName, onValueChange = { ingName = it }, label = { Text("Ingredient") }, singleLine = true, modifier = Modifier.weight(1.4f))
                        OutlinedTextField(value = ingStock, onValueChange = { ingStock = it.filter { c -> c.isDigit() || c == '.' } }, label = { Text("Qty") }, singleLine = true, modifier = Modifier.weight(0.7f))
                        OutlinedTextField(value = ingLow, onValueChange = { ingLow = it.filter { c -> c.isDigit() || c == '.' } }, label = { Text("Min") }, singleLine = true, modifier = Modifier.weight(0.7f))
                    }
                    Button(
                        onClick = {
                            onSaveInventory(null, ingName, ingUnit, ingStock.toDoubleOrNull() ?: 0.0, ingLow.toDoubleOrNull() ?: 0.0, "")
                            ingName = ""
                            ingStock = ""
                            ingLow = ""
                        },
                        enabled = ingName.isNotBlank(),
                        modifier = Modifier.fillMaxWidth().height(48.dp),
                        shape = RoundedCornerShape(12.dp),
                    ) { Text("Add Ingredient Stock") }
                    if (inventory.isEmpty()) {
                        Text("No ingredients recorded yet. Add real opening stock to track low-stock alerts.", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    } else {
                        inventory.forEach { item ->
                            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(item.name, style = MaterialTheme.typography.labelLarge, color = if (item.isLowStock) StatusSuspicious else MaterialTheme.colorScheme.onSurface)
                                    Text("${item.currentStock} ${item.unit} (alert ≤ ${item.lowStockThreshold})", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                                IconButton(onClick = { onDeleteInventory(item.id) }) {
                                    Icon(Icons.Rounded.DeleteOutline, contentDescription = "Delete ${item.name}", tint = StatusSuspicious)
                                }
                            }
                        }
                    }
                }
            }
        }

        item(key = "expenses_card") {
            Card(
                shape = RoundedCornerShape(20.dp),
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
            ) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Expenses & Financial Summary", style = MaterialTheme.typography.titleMedium)
                    Text(
                        if (expenses.isEmpty()) "No cost records entered yet (profit withheld until costs are recorded)."
                        else "Recorded Expenses: ₹${"%.2f".format(totalExpensesInr)} · Net: ₹${"%.2f".format(confirmedTotal - totalExpensesInr)}",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        OutlinedTextField(value = expDesc, onValueChange = { expDesc = it }, label = { Text("Expense note") }, singleLine = true, modifier = Modifier.weight(1.4f))
                        OutlinedTextField(value = expAmount, onValueChange = { expAmount = it.filter { c -> c.isDigit() || c == '.' } }, label = { Text("₹") }, singleLine = true, modifier = Modifier.weight(0.7f))
                    }
                    Button(
                        onClick = {
                            onAddExpense(expCategory, expDesc, expAmount.toDoubleOrNull() ?: 0.0)
                            expDesc = ""
                            expAmount = ""
                        },
                        enabled = expDesc.isNotBlank() && (expAmount.toDoubleOrNull() ?: 0.0) > 0.0,
                        modifier = Modifier.fillMaxWidth().height(48.dp),
                        shape = RoundedCornerShape(12.dp),
                    ) { Text("Record Expense") }
                }
            }
        }

        item(key = "business_reports") {
            Card(
                shape = RoundedCornerShape(20.dp),
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
            ) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Icon(Icons.Rounded.Assessment, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
                        Text("Operations Report (Live Orders)", style = MaterialTheme.typography.titleMedium)
                    }
                    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                    Text("Total Orders: ${orders.size} · Collected: $collectedCount", style = MaterialTheme.typography.bodyMedium)
                    Text("Confirmed Prepaid UPI Revenue: ₹$confirmedTotal", style = MaterialTheme.typography.titleSmall, color = StatusConfirmed, fontWeight = FontWeight.Bold)
                    Text(
                        "Customer Roles: $studentCount Students · $facultyCount Faculty / Staff · $visitorCount Visitors",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    OutlinedButton(
                        onClick = {
                            val csv = WorkloadEngine.exportOrdersCsv(orders, includeCustomerContact = false)
                            val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                            cm.setPrimaryClip(ClipData.newPlainText("Smart Canteen Orders CSV", csv))
                            Toast.makeText(context, "Copied anonymized CSV (${orders.size} rows)", Toast.LENGTH_SHORT).show()
                        },
                        modifier = Modifier.fillMaxWidth().height(48.dp),
                        shape = RoundedCornerShape(12.dp),
                    ) { Text("Copy Anonymized Orders CSV") }
                }
            }
        }

        item(key = "admin_security_card") {
            Card(
                shape = RoundedCornerShape(20.dp),
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
            ) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Icon(Icons.Rounded.Lock, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
                            Column {
                                Text("Admin Account & Security", style = MaterialTheme.typography.titleMedium)
                                Text(
                                    "Signed in as $adminUsername",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                )
                            }
                        }
                        IconButton(onClick = { showPasswords = !showPasswords }) {
                            Icon(
                                imageVector = if (showPasswords) Icons.Rounded.VisibilityOff else Icons.Rounded.Visibility,
                                contentDescription = if (showPasswords) "Hide passwords" else "Show passwords",
                            )
                        }
                    }

                    if (isUsingDefaultPassword) {
                        Surface(
                            color = StatusUnverifiedBg,
                            shape = RoundedCornerShape(12.dp),
                            border = BorderStroke(1.dp, StatusUnverified.copy(alpha = 0.35f)),
                        ) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(10.dp),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                verticalAlignment = Alignment.Top,
                            ) {
                                Icon(
                                    Icons.Rounded.WarningAmber,
                                    contentDescription = null,
                                    tint = StatusUnverified,
                                    modifier = Modifier.size(18.dp),
                                )
                                Text(
                                    text = "Default local development password is still active. Change it before public deployment.",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = StatusUnverified,
                                )
                            }
                        }
                    }

                    val visual = if (showPasswords) VisualTransformation.None else PasswordVisualTransformation()
                    OutlinedTextField(
                        value = currentPassword,
                        onValueChange = { currentPassword = it },
                        label = { Text("Current Password") },
                        singleLine = true,
                        visualTransformation = visual,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                        modifier = Modifier
                            .fillMaxWidth()
                            .testTag("admin_current_password_input"),
                    )
                    OutlinedTextField(
                        value = newPassword,
                        onValueChange = { newPassword = it },
                        label = { Text("New Password (min 8 characters)") },
                        singleLine = true,
                        visualTransformation = visual,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                        modifier = Modifier
                            .fillMaxWidth()
                            .testTag("admin_new_password_input"),
                    )
                    OutlinedTextField(
                        value = confirmPassword,
                        onValueChange = { confirmPassword = it },
                        label = { Text("Confirm New Password") },
                        singleLine = true,
                        visualTransformation = visual,
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                        modifier = Modifier
                            .fillMaxWidth()
                            .testTag("admin_confirm_password_input"),
                    )
                    Button(
                        onClick = {
                            onChangeAdminPassword(currentPassword, newPassword, confirmPassword)
                            currentPassword = ""
                            newPassword = ""
                            confirmPassword = ""
                        },
                        enabled = currentPassword.isNotBlank() && newPassword.length >= 8 && confirmPassword.isNotBlank(),
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(48.dp)
                            .testTag("change_admin_password_button"),
                        shape = RoundedCornerShape(12.dp),
                    ) {
                        Icon(Icons.Rounded.Lock, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(8.dp))
                        Text("Update Admin Password")
                    }

                    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)

                    OutlinedButton(
                        onClick = onLogoutAdmin,
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(48.dp)
                            .testTag("admin_logout_button"),
                        shape = RoundedCornerShape(12.dp),
                        colors = ButtonDefaults.outlinedButtonColors(contentColor = StatusSuspicious),
                    ) {
                        Icon(Icons.AutoMirrored.Rounded.Logout, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(8.dp))
                        Text("Sign Out of Admin Portal")
                    }
                }
            }
        }

        item(key = "notifications_privacy_card") {
            Card(
                shape = RoundedCornerShape(20.dp),
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
            ) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Icon(Icons.Rounded.NotificationsActive, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
                        Text("Operational Alerts (Lock-Screen Private)", style = MaterialTheme.typography.titleMedium)
                    }
                    Text(
                        "Student names, mobile numbers, UTR references, and payment amounts are hidden on the lock screen via VISIBILITY_PRIVATE.",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Button(
                            onClick = {
                                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && !hasNotifPermission) {
                                    notifPermLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                                } else {
                                    val posted = CanteenNotificationHelper.postOperationalAlert(
                                        context = context,
                                        notificationId = 9001,
                                        type = OpsAlertType.PAYMENT_REVIEW_REQUIRED,
                                        privateTitle = "Smart Canteen Admin — Alert Check",
                                        privateBody = "Private operational notification active. Student PII stays hidden when locked.",
                                    )
                                    Toast.makeText(
                                        context,
                                        if (posted) "Sent test alert (private on lock screen)." else "Enable notifications in Android Settings.",
                                        Toast.LENGTH_SHORT,
                                    ).show()
                                }
                            },
                            modifier = Modifier.fillMaxWidth().height(48.dp).testTag("admin_enable_notif_btn"),
                            shape = RoundedCornerShape(12.dp),
                        ) {
                            Text(if (hasNotifPermission) "Send Private Test Alert" else "Enable Operational Alerts")
                        }
                    }
                }
            }
        }

        item(key = "audit_history") {
            Card(
                shape = RoundedCornerShape(20.dp),
                colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
                border = BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant),
            ) {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Icon(Icons.Rounded.History, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
                        Text("Admin & Payment Audit History", style = MaterialTheme.typography.titleMedium)
                    }
                    if (auditLogs.isEmpty()) {
                        Text(
                            "Menu edits, price updates, slot changes, payment decisions, and pickup collections will appear here.",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    } else {
                        auditLogs.take(20).forEach { log ->
                            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    "${log.paymentState} · ${log.submittedBy} · Ref ${log.orderId.take(8)}",
                                    style = MaterialTheme.typography.labelMedium,
                                    fontWeight = FontWeight.Bold,
                                )
                                Text(log.summary, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                    }
                }
            }
        }

        item(key = "counter_qr") {
            val qrPayload = syncState.publicWebsiteUrl.trim().ifBlank { "PENDING_VERCEL_DEPLOYMENT" }
            CampusQrPosterCard(payload = qrPayload)
            if (syncState.publicWebsiteUrl.isBlank()) {
                Text(
                    "Note: QR poster encodes a placeholder until you enter your deployed Vercel HTTPS website URL in Central Backend & Live Sync above.",
                    style = MaterialTheme.typography.bodySmall,
                    color = StatusUnverified,
                    modifier = Modifier.padding(horizontal = 4.dp, vertical = 6.dp),
                )
            }
        }
    }
}
